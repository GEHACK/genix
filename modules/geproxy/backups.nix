{
  config,
  lib,
  pkgs,
  loom_url,
  ...
}:
let
  cfg = config.geproxy.backups;
  dir = "/srv/backups";
  inherit (config.services.buildFanout) sshKeyFile;

  ssh = pkgs.writeShellScriptBin "ssh" ''
    exec ${lib.getExe pkgs.openssh} \
      -i ${sshKeyFile} \
      -o ConnectTimeout=5 \
      -o BatchMode=yes \
      -o StrictHostKeyChecking=no \
      -o UserKnownHostsFile=/dev/null \
      -o LogLevel=ERROR \
      "$@"
  '';

  settings = pkgs.writeText "btrbk-teammachines.conf" ''
    backend btrfs-progs
    ssh_user root
    stream_compress zstd
    snapshot_dir snapshots
    snapshot_preserve_min latest
    snapshot_preserve no
    target_preserve_min ${cfg.keepAll}
    target_preserve ${toString cfg.keepDaily}d
  '';

  sanitize = "tr -c 'A-Za-z0-9_-' '_'";

  pull = pkgs.writeShellApplication {
    name = "backup-pull";
    runtimeInputs = [
      ssh
      pkgs.btrbk
      pkgs.btrfs-progs
      pkgs.coreutils
      pkgs.curl
      pkgs.findutils
      pkgs.jq
      pkgs.zstd
    ];
    text = ''
      shopt -s nullglob
      mkdir -p ${dir}/by-team
      failed=0

      mapfile -t hosts < <(curl -fsS ${loom_url}/api/inventory | jq -r '.[]' | sort -V)
      for ip in "''${hosts[@]}"; do
        if ! ssh -n "root@$ip" test -d /btrfs/team; then
          echo "backup-pull: skipping $ip, it has no /btrfs/team" >&2
          continue
        fi

        mkdir -p "${dir}/$ip"
        conf="$RUNTIME_DIRECTORY/$ip.conf"
        { cat ${settings}; printf 'volume ssh://%s/btrfs\n target ${dir}/%s\n subvolume team\n' "$ip" "$ip"; } >"$conf"
        if ! btrbk -c "$conf" run; then
          echo "backup-pull: btrbk failed for $ip" >&2
          failed=1
          continue
        fi

        backups=("${dir}/$ip"/team.*)
        [ "''${#backups[@]}" -gt 0 ] || continue
        latest=$(basename "''${backups[-1]}")
        if team=$(curl -fs "${loom_url}/api/team-info/$ip" | jq -er .name); then
          ln -sfn "../$ip/$latest" "${dir}/by-team/$(printf '%s' "$team" | ${sanitize}).''${latest#team.}"
        fi
      done

      find ${dir}/by-team -xtype l -delete
      exit "$failed"
    '';
  };

  backups = pkgs.writeShellApplication {
    name = "backups";
    excludeShellChecks = [ "SC2029" ];
    runtimeInputs = [
      ssh
      pkgs.btrfs-progs
      pkgs.coreutils
      pkgs.zstd
    ];
    text = ''
      usage() {
        cat >&2 <<EOF
      usage: backups ip <ip>
             backups team <team>
             backups teams
             backups restore <team>.<time> | <ip>/team.<time> <ip>
      EOF
        exit 1
      }

      shopt -s nullglob
      case "''${1:-}" in
      ip)
        [ $# -eq 2 ] || usage
        for backup in "${dir}/$2"/team.*; do
          echo "$2/$(basename "$backup")"
        done
        ;;
      team)
        [ $# -eq 2 ] || usage
        for link in "${dir}/by-team/$(printf '%s' "$2" | ${sanitize})".*; do
          target=$(readlink "$link")
          echo "$(basename "$link") -> ''${target#../}"
        done
        ;;
      teams)
        [ $# -eq 1 ] || usage
        declare -A count latest
        for link in ${dir}/by-team/*; do
          name=$(basename "$link")
          team=''${name%.*}
          count[$team]=$((''${count[$team]:-0} + 1))
          latest[$team]=$name
        done
        printf '%s\n' "''${!count[@]}" | sort | while read -r team; do
          printf '%-32s %4d backups, latest %s\n' "$team" "''${count[$team]}" "''${latest[$team]}"
        done
        ;;
      restore)
        [ $# -eq 3 ] || usage
        if [ -L "${dir}/by-team/$2" ]; then
          source=$(readlink -f "${dir}/by-team/$2")
        else
          source="${dir}/$2"
        fi
        [ -d "$source" ] && [[ "$(basename "$source")" == team.* ]] || { echo "backups: no backup $2" >&2; exit 1; }
        ip=$3
        received="/btrfs/restore/$(basename "$source")"

        ssh -n "root@$ip" team-restore --check
        ssh -n "root@$ip" "mkdir -p /btrfs/restore && if [ -e $received ]; then btrfs subvolume delete $received; fi"
        btrfs send "$source" | zstd | ssh "root@$ip" "zstd -d | btrfs receive /btrfs/restore"
        ssh -n "root@$ip" team-restore "$received"
        ;;
      *)
        usage
        ;;
      esac
    '';
  };
in
{
  options.geproxy.backups = {
    enable = lib.mkEnableOption "pulling /home/team from every station in the loom inventory into ${dir} one by one, and the `backups` command to list and restore them";

    interval = lib.mkOption {
      type = lib.types.str;
      default = "*:0/5";
      description = "When a round over all stations starts, as a systemd calendar event.";
    };

    keepAll = lib.mkOption {
      type = lib.types.str;
      default = "24h";
      description = "How long every backup is kept, as a btrbk duration. The latest backup of each station is always kept.";
    };

    keepDaily = lib.mkOption {
      type = lib.types.ints.positive;
      default = 14;
      description = "Days one backup per day is kept after `keepAll`.";
    };
  };

  config = lib.mkIf cfg.enable {
    environment.systemPackages = [ backups ];

    systemd.services.backup-pull = {
      description = "Back up /home/team from every station, one by one";
      serviceConfig = {
        Type = "oneshot";
        ExecStart = lib.getExe pull;
        RuntimeDirectory = "backup-pull";
        Nice = 10;
        IOSchedulingClass = "best-effort";
      };
    };

    systemd.timers.backup-pull = {
      wantedBy = [ "timers.target" ];
      timerConfig = {
        OnCalendar = cfg.interval;
        AccuracySec = "1s";
      };
    };
  };
}
