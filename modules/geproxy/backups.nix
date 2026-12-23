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

  # ServerAlive: a machine that freezes halfway would otherwise hold its
  # command, and with it the whole backup round, for hours.
  ssh = pkgs.writeShellScriptBin "ssh" ''
    exec ${lib.getExe pkgs.openssh} \
      -i ${sshKeyFile} \
      -o ConnectTimeout=5 \
      -o ServerAliveInterval=10 \
      -o ServerAliveCountMax=3 \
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

  # A line cut off by a full disk or a power cut must not take the others along.
  readHistory = ''
    read_history() {
      { cat ${dir}/history.jsonl 2>/dev/null || true; } | jq -cR 'fromjson? // empty'
    }
  '';

  # Teams that were moved while loom could not record it: loom still has them in
  # one of the `from` seats, but their files are at `to`.
  pending = ''
    def pending:
      [.[] | select(.result != "failed" and .action != "rollback" and .action != "now")]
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
      ${readHistory}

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
          --arg now "$(date -Iseconds)" \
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
          # On a full disk, go on: a move needs what loom says, not the copy of it.
          if ! { cache=$(mktemp ${dir}/.loom.json.XXXXXX) && printf '%s\n' "$out" >"$cache" \
            && chmod 0644 "$cache" && mv "$cache" ${dir}/loom.json; }; then
            echo "backup-seats: warning: could not save what loom reports in ${dir}" >&2
            rm -f "$cache"
          fi
        fi
      elif [ -r ${dir}/loom.json ]; then
        out=$(jq -c '.loom = false' ${dir}/loom.json)
      else
        out='{"loom":false,"seen":null,"teams":[],"stations":[],"map":null}'
      fi

      jq -c --slurpfile history <(read_history) '${pending}
        ($history | pending) as $moved
        | .teams |= map(. as $t
          | ([$moved[] | select(.team_id == $t.id and (.from | index([$t.ip])))] | first) as $m
          | .unassigned = ($m != null)
          | if $m then .ip = $m.to else . end)' <<<"$out"
    '';
  };

  backupStation = pkgs.writeShellApplication {
    name = "backup-station";
    runtimeInputs = [
      ssh
      # nixpkgs' btrbk puts its own openssh first on PATH, which has no key.
      (pkgs.btrbk.override { openssh = ssh; })
      pkgs.btrfs-progs
      pkgs.coreutils
      pkgs.curl
      pkgs.jq
      pkgs.util-linux
      pkgs.zstd
    ];
    text = ''
      ${readHistory}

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
      team=$(read_history | jq -rs --arg ip "$ip" --arg team "$team" '${pending}
        pending as $moved
        | if $team == "" then [$moved[] | select(.to == $ip) | .team_id] | first // ""
          elif any($moved[]; .team_id == $team and .to != $ip and (.from | index([$ip]))) then ""
          else $team end')

      [ -n "$team" ] || exit 0
      if [[ $team =~ ^[A-Za-z0-9_.-]+$ ]]; then
        stamp=''${latest#team.}
        link="${dir}/by-team/$team.$stamp"
        n=1
        # Right after a move, both seats of a team can have a backup of the same minute.
        while [ -L "$link" ] && [ "$(readlink "$link")" != "../$ip/$latest" ]; do
          link="${dir}/by-team/$team.''${stamp}_$((n++))"
        done
        ln -sfn "../$ip/$latest" "$link"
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
      backupSeats
      backupStation
      pkgs.btrfs-progs
      pkgs.coreutils
      pkgs.findutils
      pkgs.gnugrep
      pkgs.grpcurl
      pkgs.jq
      pkgs.util-linux
      pkgs.zstd
    ];
    text = ''
      # Every argument ends up in a path or an ssh command: keep the patterns ASCII.
      export LC_ALL=C
      shopt -s nullglob

      ${rpc}
      ${readHistory}

      usage() {
        cat >&2 <<EOF
      usage: backups ip <ip>
             backups team <id>
             backups teams
             backups restore <ip>/team.<time> <ip>
             backups move <id> <ip> [--backup <ip>/team.<time> | --fresh] [--login] [--by <name>]
             backups rollback <id> <ip>/team.<time> [--backup-first] [--login] [--by <name>]
             backups now <id>
             backups assign <id> <ip> [--by <name>]
             backups state
             backups history
             backups log <name from the history>
      EOF
        exit 1
      }
      fail() {
        echo "backups: $1" >&2
        exit 1
      }

      valid_ip() { [[ $1 =~ ^[0-9]+(\.[0-9]+){3}$ ]] || fail "not an ip: $1"; }
      valid_name() { [[ $1 =~ ^[A-Za-z0-9_.-]+$ ]] || fail "not a team id or name: $1"; }
      valid_backup() { [[ $1 =~ ^[0-9]+(\.[0-9]+){3}/team\.[0-9T_]+$ ]] || fail "not a backup: $1"; }

      # The backups of a team as <ip>/team.<time>, oldest first.
      team_backups() {
        local link target
        for link in "${dir}/by-team/$1".*; do
          # Not the links of a team whose id merely starts with this one.
          [[ ''${link#"${dir}/by-team/$1."} != *.* ]] || continue
          target=$(readlink "$link")
          target=''${target#../}
          if [ -d "${dir}/$target" ]; then echo "$target"; fi
        done
      }

      # Sets $team and $current (its seat, may be empty).
      load_team() {
        local seats
        seats=$(backup-seats)
        [ "$(jq .loom <<<"$seats")" = true ] || echo "backups: loom is not reachable, using the teams it last reported"
        team=$(jq -r --arg id "$id" 'first(.teams[] | select(.id == $id) | .name) // empty' <<<"$seats")
        [ -n "$team" ] || fail "no team $id"
        current=$(jq -r --arg id "$id" 'first(.teams[] | select(.id == $id) | .ip) // empty' <<<"$seats")
        other=$(jq -r --arg id "$id" --arg ip "$to" 'first(.teams[] | select(.ip == $ip and .id != $id) | .name) // empty' <<<"$seats")
      }

      lock() {
        exec 8>"/run/lock/backups-$1.lock"
        flock -w 600 8 || fail "$1 stays locked"
      }

      # One command at a time for a team and for a machine, also across ssh
      # sessions, held until the command ends. Not the lock of the periodic
      # backups: those are waited for. Called after keep_log, whose tee would
      # otherwise inherit the lock and hold it a little longer than the command.
      claim() { # <lock name> <what it is>
        local fd
        exec {fd}>"/run/lock/backups-job-$1.lock"
        flock -n "$fd" || fail "$2 is busy with another command"
      }

      # Copies a backup to a station and restores it there. Not split with $(...):
      # `set -e` is off inside a command substitution.
      restore_to() {
        local received
        received="/btrfs/restore/$(basename "$1")"
        lock "$2"
        echo "backups: copying $1 to $2"
        ssh -n "root@$2" "mkdir -p /btrfs/restore && if [ -e $received ]; then btrfs subvolume delete $received >/dev/null; fi"
        btrfs send -q "${dir}/$1" | zstd | ssh "root@$2" "zstd -d | btrfs receive /btrfs/restore >/dev/null"
        echo "backups: restoring /home/team on $2"
        ssh -n "root@$2" team-restore "''${@:3}" "$received"
      }

      log_in() {
        echo "backups: logging the team in on $1"
        ssh -n "root@$1" team-restore --login || echo "backups: warning: log the team in on $1 by hand" >&2
      }

      # From here on the output is also kept in a log, and however the command
      # ends it gets a line in the history.
      keep_log() {
        log="$(date +%Y%m%dT%H%M%S)-$action-$$.log"
        umask 022
        mkdir -p ${dir}/logs || true # tee says so and goes on without the log
        # -p: if whoever ran this leaves, the work and the log still go on.
        exec > >(tee -p "${dir}/logs/$log") 2>&1
        trap record EXIT
      }

      record() {
        trap - EXIT
        # Not glued to a line that was cut off. When it cannot be written, the
        # work is still done: the exit code says how that went.
        if ! { { [ -z "$(tail -c 1 ${dir}/history.jsonl 2>/dev/null)" ] || echo >>${dir}/history.jsonl; } \
          && jq -nc --arg time "$(date -Iseconds)" --arg by "$by" --arg action "$action" --arg team_id "$id" \
            --arg team "$team" --arg from "$current" --arg to "$to" --arg backup "$backup" --arg result "$result" \
            --arg log "$log" \
            '$ARGS.named | map_values(if . == "" then null else . end)' >>${dir}/history.jsonl \
          && chmod 0644 ${dir}/history.jsonl; }; then
          echo "backups: warning: could not write this to the history" >&2
        fi
        case $result in
        ok) exit 0 ;;
        unassigned) exit 3 ;;
        *) exit 1 ;;
        esac
      }

      assign() {
        rpc admin.v1.TeamService/SetIp "$(jq -nc --arg team "$id" --arg ip "$1" '{teamId: $team, ip: $ip}')" >/dev/null
      }

      state() {
        local seats
        seats=$(backup-seats)
        jq -nc \
          --slurpfile seats <(printf '%s' "$seats") \
          --slurpfile history <(read_history) \
          --rawfile links <(find ${dir}/by-team -type l -printf '%f\t%l\n' 2>/dev/null) \
          --arg now "$(date +%Y%m%dT%H%M)" \
          --argjson disk_used "$(df --output=pcent ${dir} | tr -dc 0-9)" \
          '
          def secs: .[0:13] | strptime("%Y%m%dT%H%M") | mktime;
          ($links | split("\n") | map(select(. != "") | split("\t")) | sort_by(.[0]) | map({key: (.[0] | sub("\\.[^.]*$"; "")), value: (.[1] | ltrimstr("../"))}) | from_entries) as $latest
          | $seats[0] + {$disk_used}
          | .teams |= map(. + (if $latest[.id] then {latest: $latest[.id], age: (($now | secs) - ($latest[.id] | split("team.")[1] | secs))} else {latest: null, age: null} end))
          | (.teams | map(select(.ip) | .ip)) as $taken
          | .stations |= map(. as $s | . + {leftover: (if ($taken | index($s.ip)) then null else ([$history[] | select(.result != "failed" and .action != "now" and (.from == $s.ip or .to == $s.ip))] | last | if . != null and .from == $s.ip and .to != $s.ip then .team else null end) end)})
          '
      }

      action="''${1:-}"
      [ $# -gt 0 ] && shift

      # Positional arguments, then flags.
      case "$action" in
      move | rollback | assign)
        [ $# -ge 2 ] || usage
        id=$1
        valid_name "$id"
        if [ "$action" = rollback ]; then
          backup=$2 to=""
          valid_backup "$backup"
        else
          backup="" to=$2
          valid_ip "$to"
        fi
        shift 2
        ;;
      now)
        [ $# -ge 1 ] || usage
        id=$1 backup="" to=""
        valid_name "$id"
        shift
        ;;
      ip | team | log)
        [ $# -eq 1 ] || usage
        ;;
      restore)
        [ $# -eq 2 ] || usage
        ;;
      teams | state | history)
        [ $# -eq 0 ] || usage
        ;;
      *)
        usage
        ;;
      esac

      fresh="" login="" backup_first="" by=root
      case "$action" in
      move | rollback | assign | now)
        while [ $# -gt 0 ]; do
          case "$action $1" in
          "move --backup")
            [ $# -ge 2 ] || usage
            backup=$2
            valid_backup "$backup"
            shift
            ;;
          "move --fresh") fresh=1 ;;
          "move --login" | "rollback --login") login=1 ;;
          "rollback --backup-first") backup_first=1 ;;
          *" --by")
            [ $# -ge 2 ] || usage
            by=$2
            valid_name "$by"
            shift
            ;;
          *) usage ;;
          esac
          shift
        done
        ;;
      esac

      case "$action" in
      ip)
        valid_ip "$1"
        for found in "${dir}/$1"/team.*; do
          echo "$1/$(basename "$found")"
        done
        ;;
      team)
        valid_name "$1"
        team_backups "$1"
        ;;
      teams)
        state | jq -r '.teams[] | [.id, .name, .ip // "-", .latest // "-"] | @tsv'
        ;;
      state)
        state
        ;;
      history)
        read_history | tail -n 100 | jq -sc reverse
        ;;
      log)
        [[ $1 =~ ^[0-9]{8}T[0-9]{6}-[a-z]+-[0-9]+\.log$ ]] || fail "not a log: $1"
        cat "${dir}/logs/$1"
        ;;
      restore)
        valid_backup "$1"
        valid_ip "$2"
        [ -d "${dir}/$1" ] || fail "no backup $1"
        claim "$2" "$2"
        ssh -n "root@$2" team-restore --check
        restore_to "$1" "$2"
        ;;
      now)
        team="" current="" result=failed
        keep_log
        claim "team-$id" "team $id"
        load_team
        [ -n "$current" ] || fail "$team has no seat"
        claim "$current" "$current"
        to=$current
        backup-station "$current" || fail "no backup of $team, $current was skipped or failed"
        backup=$(team_backups "$id" | tail -n 1)
        result=ok
        echo "backups: backed up $team at $current"
        ;;
      move)
        team="" current="" result=failed
        [ -z "$backup" ] || [ -z "$fresh" ] || usage
        keep_log
        # Before looking who sits where, so that stays true until we are done.
        claim "team-$id" "team $id"
        claim "$to" "$to"
        load_team
        [ "$to" != "$current" ] || fail "$team already sits at $to, use backups rollback"
        [ -z "$current" ] || claim "$current" "$current"
        [ -z "$other" ] || fail "$to belongs to $other"
        ssh -n "root@$to" test -d /btrfs/team || fail "$to is not reachable"

        # A crashed machine cannot give a fresh backup, which must not stop the move.
        unreachable=""
        if [ -n "$fresh" ] && { [ -z "$current" ] || ! ssh -n "root@$current" true; }; then
          unreachable="backups: warning: the old seat ''${current:+$current }is not reachable, so the latest backup is used instead of a fresh one"
          echo "$unreachable"
          fresh=""
        fi

        if [ -n "$fresh" ]; then
          # It answers, so it may hold newer work: stop rather than leave that behind.
          no_fresh="no fresh backup of $current, nothing was moved; use the latest backup instead"
          echo "backups: logging out $current and backing it up"
          ssh -n "root@$current" team-restore --logout || fail "$no_fresh"
          backup-station "$current" || fail "$no_fresh"
          found=("${dir}/$current"/team.*)
          [ "''${#found[@]}" -gt 0 ] || fail "$no_fresh"
          backup="$current/$(basename "''${found[-1]}")"
        elif [ -n "$backup" ]; then
          team_backups "$id" | grep -xF "$backup" >/dev/null || fail "$backup is not a backup of $team"
        else
          backup=$(team_backups "$id" | tail -n 1)
          [ -n "$backup" ] || fail "there is no backup of $team"
        fi

        restore_to "$backup" "$to" --logout
        if assign "$to"; then
          result=ok
          echo "backups: $team now sits at $to"
        else
          result=unassigned
          echo "backups: the files are on $to, but the seat is not assigned: run backups assign $id $to" >&2
        fi
        [ -z "$login" ] || log_in "$to"
        # Again at the end, where it is not missed.
        [ -z "$unreachable" ] || echo "$unreachable"
        ;;
      rollback)
        team="" current="" result=failed
        keep_log
        claim "team-$id" "team $id"
        load_team
        [ -n "$current" ] || fail "$team has no seat"
        claim "$current" "$current"
        to=$current
        team_backups "$id" | grep -xF "$backup" >/dev/null || fail "$backup is not a backup of $team"
        if [ -n "$backup_first" ]; then
          echo "backups: backing up $to first"
          backup-station "$to" || fail "could not back up $to, nothing was changed"
        fi
        restore_to "$backup" "$to" --logout
        result=ok
        echo "backups: $team is back at $backup"
        [ -z "$login" ] || log_in "$to"
        ;;
      assign)
        team="" current="" result=failed
        keep_log
        claim "team-$id" "team $id"
        claim "$to" "$to"
        load_team
        # Once per machine: a second lock of our own would refuse us.
        [ -z "$current" ] || [ "$current" = "$to" ] || claim "$current" "$current"
        assign "$to" || fail "loom did not assign $to to $team"
        result=ok
        echo "backups: $team now sits at $to"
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

    package = lib.mkOption {
      type = lib.types.package;
      readOnly = true;
      default = backups;
      defaultText = lib.literalMD "the `backups` command";
      description = "The `backups` command, for services that call it.";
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
