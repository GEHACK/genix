{
  config,
  lib,
  pkgs,
  loom-src,
  ...
}:
let
  cfg = config.geproxy.backups;
  dir = "/srv/backups";
  inherit (config.services.buildFanout) sshKeyFile;
  loom = config.services.loom-backend.listenAddress;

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

  protovalidate = pkgs.fetchFromGitHub {
    owner = "bufbuild";
    repo = "protovalidate";
    rev = "v1.0.0";
    hash = "sha256-LrH8r1pLWe5BFaxY41BcCg/xnx93JxrxXTmVWztPELc=";
  };

  # Loom's gRPC API, compiled from the protos of the loom we run.
  loomApi = pkgs.runCommand "loom.protoset" { nativeBuildInputs = [ pkgs.protobuf ]; } ''
    cd ${loom-src}
    protoc -I proto -I ${protovalidate}/proto/protovalidate --include_imports -o $out \
      v1/admin/team.proto v1/admin/station.proto v1/admin/contest.proto v1/map/map.proto v1/station/station.proto
  '';

  rpc = ''
    rpc() {
      # grpcurl expands the token from its environment, so it never appears in a command line.
      # shellcheck disable=SC2016
      LOOM_TOKEN=$(<"''${LOOM_TOKEN_FILE:-${config.sops.secrets."loom.authToken".path}}") \
        grpcurl -plaintext -max-time 10 -emit-defaults -expand-headers \
          -H 'authorization: Bearer ''${LOOM_TOKEN}' -protoset ${loomApi} -d "$2" ${loom} "$1"
    }
  '';

  # Teams that were moved while loom could not record it: loom still has them in
  # one of the `from` seats, but their files are at `to`.
  pending = ''
    def pending:
      [.[] | select(.result != "failed" and .action != "rollback")]
      | group_by(.team_id)
      | map(reduce .[] as $r (null;
          if $r.result == "unassigned"
          then {team_id: $r.team_id, from: ((.from // []) + [$r.from]), to: $r.to}
          else null end)
        | select(. != null));
  '';

  backupSeats = pkgs.writeShellApplication {
    name = "backup-seats";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.curl
      pkgs.grpcurl
      pkgs.jq
    ];
    text = ''
      ${rpc}

      seat_map() {
        local contest id map
        contest=$(rpc admin.v1.ContestService/GetNextContest '{}') || return
        id=$(jq -e .mapId <<<"$contest") || return
        map=$(rpc map.v1.MapService/GetMap "{\"id\":$id}") || return
        jq -c '{
          walls: [.elements[] | .wall // empty | {x1: .start.x, y1: .start.y, x2: .end.x, y2: .end.y}],
          seats: [.elements[] | .seat // empty | {
            x: .location.x,
            y: .location.y,
            rotation: ({ROTATION_90: 90, ROTATION_180: 180, ROTATION_270: 270}[.rotation // ""] // 0),
            ip: (if (.ip // "") == "" then null else .ip end)
          }]
        }' <<<"$map"
      }

      # Called as a condition, where `set -e` is off: every step returns on its own.
      live() {
        local teams stations inventory map
        teams=$(rpc admin.v1.TeamService/GetActiveTeams '{}') || return
        stations=$(rpc admin.v1.StationService/GetStations '{}') || return
        inventory=$(curl -fsS -m 10 http://${loom}/api/inventory) || return
        map=$(seat_map) || map=null
        jq -nc \
          --slurpfile teams <(printf '%s' "$teams") \
          --slurpfile stations <(printf '%s' "$stations") \
          --slurpfile inventory <(printf '%s' "$inventory") \
          --slurpfile map <(printf '%s' "$map") \
          --argjson now "$(date +%s)" \
          '{
            loom: true,
            seen: $now,
            teams: [$teams[0].teams[] | {id, name, ip: (if (.ip // "") == "" then null else .ip end)}],
            stations: [$stations[0].stations[] | select(.reportedLabel == "team")
              | {ip, connected: (.ip as $ip | $inventory[0] | index($ip) != null)}],
            map: $map[0]
          }'
      }

      if out=$(live); then
        if [ -w ${dir} ]; then
          cache=$(mktemp ${dir}/.loom.json.XXXXXX)
          printf '%s\n' "$out" >"$cache"
          chmod 0644 "$cache"
          mv "$cache" ${dir}/loom.json
        fi
      elif [ -r ${dir}/loom.json ]; then
        out=$(jq -c '.loom = false' ${dir}/loom.json)
      else
        out='{"loom":false,"seen":0,"teams":[],"stations":[],"map":null}'
      fi

      jq -c --slurpfile history <(cat ${dir}/history.jsonl 2>/dev/null) '${pending}
        ($history | pending) as $moved
        | .teams |= map(. as $t
          | ([$moved[] | select(.team_id == $t.id and (.from | index([$t.ip])))] | first) as $m
          | if $m then .ip = $m.to else . end)' <<<"$out"
    '';
  };

  backupStation = pkgs.writeShellApplication {
    name = "backup-station";
    runtimeInputs = [
      ssh
      pkgs.btrbk
      pkgs.btrfs-progs
      pkgs.coreutils
      pkgs.curl
      pkgs.jq
      pkgs.util-linux
      pkgs.zstd
    ];
    text = ''
      ip="''${1:-}"
      [[ $ip =~ ^[0-9]+(\.[0-9]+){3}$ ]] || { echo "backup-station: not an ip: $ip" >&2; exit 1; }

      exec 9>"/run/lock/backups-$ip.lock"
      flock -w 600 9 || { echo "backup-station: $ip stays locked" >&2; exit 1; }

      if ! ssh -n "root@$ip" test -d /btrfs/team; then
        echo "backup-station: skipping $ip, not reachable or no /btrfs/team" >&2
        exit 75
      fi

      shopt -s nullglob
      mkdir -p "${dir}/$ip" ${dir}/by-team
      work=$(mktemp -d)
      trap 'rm -rf "$work"' EXIT
      { cat ${settings}; printf 'volume ssh://%s/btrfs\n target ${dir}/%s\n subvolume team\n' "$ip" "$ip"; } >"$work/btrbk.conf"
      btrbk -c "$work/btrbk.conf" run || { echo "backup-station: btrbk failed for $ip" >&2; exit 1; }

      backups=("${dir}/$ip"/team.*)
      [ "''${#backups[@]}" -gt 0 ] || exit 0
      latest=$(basename "''${backups[-1]}")

      code=$(curl -s -m 10 -o "$work/team.json" -w '%{http_code}' "http://${loom}/api/team-info/$ip") || true
      case "$code" in
      200) team=$(jq -r .id "$work/team.json") ;;
      404) team= ;;
      *) team=$(jq -r --arg ip "$ip" 'first(.teams[] | select(.ip == $ip) | .id) // empty' ${dir}/loom.json) || team= ;;
      esac
      team=$({ cat ${dir}/history.jsonl 2>/dev/null || true; } | jq -rs --arg ip "$ip" --arg team "$team" '${pending}
        pending as $moved
        | if $team == "" then [$moved[] | select(.to == $ip) | .team_id] | first // ""
          elif any($moved[]; .team_id == $team and .to != $ip and (.from | index([$ip]))) then ""
          else $team end')

      [ -n "$team" ] || exit 0
      if [[ $team =~ ^[A-Za-z0-9_.-]+$ ]]; then
        ln -sfn "../$ip/$latest" "${dir}/by-team/$team.''${latest#team.}"
      else
        echo "backup-station: no link for $ip, unexpected team id $team" >&2
      fi
    '';
  };

  pull = pkgs.writeShellApplication {
    name = "backup-pull";
    runtimeInputs = [
      backupSeats
      backupStation
      pkgs.coreutils
      pkgs.findutils
      pkgs.jq
    ];
    text = ''
      mkdir -p ${dir}/by-team
      status=0
      # shellcheck disable=SC2016
      backup-seats | jq -r '.stations[].ip' \
        | xargs -r -P ${toString cfg.parallel} -I{} \
          ${pkgs.runtimeShell} -c 'backup-station "$1" || [ $? -eq 75 ]' _ {} || status=$?
      find ${dir}/by-team -xtype l -delete
      exit "$status"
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
        for link in "${dir}/by-team/$2".*; do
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
    enable = lib.mkEnableOption "pulling /home/team from every team station loom knows into ${dir}, and the `backups` command to list, restore and move them";

    interval = lib.mkOption {
      type = lib.types.str;
      default = "*:0/5";
      description = "When a round over all stations starts, as a systemd calendar event.";
    };

    parallel = lib.mkOption {
      type = lib.types.ints.positive;
      default = 8;
      description = "Stations backed up at the same time.";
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
      description = "Back up /home/team from every team station";
      serviceConfig = {
        Type = "oneshot";
        ExecStart = lib.getExe pull;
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
