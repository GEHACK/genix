{
  config,
  lib,
  pkgs,
  ...
}:

let
  cfg = config.services.buildFanout;

  # ServerAlive: a laptop that freezes halfway would otherwise hold the deploy for hours.
  sshOpts = cfg.sshOpts ++ [
    "-o"
    "ConnectTimeout=5"
    "-o"
    "ServerAliveInterval=10"
    "-o"
    "ServerAliveCountMax=3"
    "-i"
    cfg.sshKeyFile
  ];

  fanout-deploy = pkgs.writeShellApplication {
    name = "fanout-deploy";
    runtimeInputs = with pkgs; [
      nix
      openssh
      curl
      jq
      coreutils
      findutils
    ];
    text = ''
      systemPath="''${1:-}"
      action="''${2:-switch}"
      [ -n "$systemPath" ] || { echo "fanout-deploy: no system path" >&2; exit 1; }

      export NIX_SSHOPTS=${lib.escapeShellArg (lib.concatStringsSep " " sshOpts)}

      targetsFile="$HOME/.local/state/fanout/targets"

      hosts=()
      if [ -s "$targetsFile" ]; then
        mapfile -t hosts < "$targetsFile"
        echo "fanout-deploy: targets file → ''${#hosts[@]} host(s)" >&2
      else
        mapfile -t hosts < <(curl -fsS ${lib.escapeShellArg cfg.inventoryUrl} | jq -r '.[]')
        echo "fanout-deploy: inventory API → ''${#hosts[@]} host(s)" >&2
      fi
      [ "''${#hosts[@]}" -gt 0 ] || { echo "fanout-deploy: no hosts to deploy to" >&2; exit 1; }
      echo "fanout-deploy: mirroring $systemPath ($action) to ''${#hosts[@]} hosts" >&2

      failFile="$(mktemp)"
      trap 'rm -f "$failFile"' EXIT
      export failFile

      deploy_one() {
        host="$1"
        target="${cfg.targetUser}@$host"
        ${lib.optionalString (cfg.cacheUrl != null) ''
          ssh ${lib.escapeShellArgs sshOpts} "$target" \
            "nix-store --realise --no-gc-warning '$systemPath' --option substituters ${lib.escapeShellArg cfg.cacheUrl} \
             --option require-sigs false --option connect-timeout 5 >/dev/null" \
            || echo "warn $host: substituting from ${cfg.cacheUrl} failed, copying over ssh" >&2
        ''}
        activate="'$systemPath/bin/switch-to-configuration' '$action'"
        case "$action" in
          switch|boot) activate="nix-env -p /nix/var/nix/profiles/system --set '$systemPath' && $activate" ;;
        esac
        if nix copy --to "ssh://$target" "$systemPath" \
             && ssh ${lib.escapeShellArgs sshOpts} "$target" "$activate"; then
          echo "ok   $host" >&2
        else
          echo "FAIL $host" >&2
          echo "$host" >> "$failFile"
          return 1
        fi
      }
      export -f deploy_one
      export systemPath action

      printf '%s\n' "''${hosts[@]}" \
        | xargs -r -P ${toString cfg.parallel} -I{} \
            bash -c 'deploy_one "$@"' _ {} || true

      if [ -s "$failFile" ]; then
        failed=$(wc -l < "$failFile")
        ok=$((''${#hosts[@]} - failed))
        echo "fanout-deploy: $ok ok, $failed failed (of ''${#hosts[@]}):" >&2
        while IFS= read -r h; do echo "  FAIL $h" >&2; done < "$failFile"
        exit 1
      fi
      echo "fanout-deploy: all ''${#hosts[@]} hosts done" >&2
    '';
  };

  fanout-dispatch = pkgs.writeShellApplication {
    name = "fanout-dispatch";
    runtimeInputs = with pkgs; [
      nix
      coreutils
      gawk
      gnugrep
    ];
    text = ''
      cmd="''${SSH_ORIGINAL_COMMAND:-}"
      stateDir="$HOME/.local/state/fanout"
      mkdir -p "$stateDir"
      log() { echo "fanout-dispatch: $*" >&2; }

      case "$cmd" in
        "targets")
          rm -f "$stateDir/targets"
          log "targets cleared (will use inventory API)" ;;
        "targets "*)
          raw="''${cmd#targets }"
          raw="''${raw//,/ }"
          hosts=()
          for h in $raw; do
            [ -n "$h" ] && hosts+=("$h")
          done
          if [ "''${#hosts[@]}" -eq 0 ]; then
            rm -f "$stateDir/targets"
            log "targets cleared (will use inventory API)"
          else
            printf '%s\n' "''${hosts[@]}" > "$stateDir/targets"
            log "targets set (''${#hosts[@]}): ''${hosts[*]}"
          fi ;;

        *"nix-store --serve"*)
          exec nix-store --serve --write ;;
        *"nix daemon --stdio"*|*"nix-daemon --stdio"*)
          exec nix daemon --stdio ;;
        *"test -d /run/systemd/system"*)
          exec test -d /run/systemd/system ;;
        *"test -f /nix/store/"*"/nixos-version"*)
          path="$(printf '%s' "$cmd" | grep -oE '/nix/store/[^[:space:]"'"'"']+/nixos-version' | head -n1 || true)"
          [ -n "$path" ] || { log "no /nix/store nixos-version path in: $cmd"; exit 1; }
          exec test -f "$path" ;;

        *"build"*"--print-out-paths"*)
          drv="$(printf '%s' "$cmd" | grep -oE '/nix/store/[^[:space:]"'"'"']+\.drv' | head -n1 || true)"
          [ -n "$drv" ] || { log "no derivation in build command: $cmd"; exit 1; }
          dryRun=()
          case "$cmd" in *"--dry-run"*) dryRun=(--dry-run) ;; esac
          log "building $drv"
          exec nix --extra-experimental-features 'nix-command flakes' \
            build "$drv^*" --print-out-paths --no-link --print-build-logs "''${dryRun[@]}" ;;

        *"nix-env"*"--set"*)
          # `|| true` so a no-match grep doesn't trip `set -e` silently.
          path="$(printf '%s' "$cmd" | grep -oE '/nix/store/[^[:space:]"'"'"']+-nixos-system-[^[:space:]"'"'"'/]+' | head -n1 || true)"
          case "$path" in
            */nix/store/*nixos-system*) : ;;
            *) log "captured path doesn't look like a system closure: '$path' (cmd: $cmd)"; exit 1 ;;
          esac
          nix-env -p "$stateDir/profile" --set "$path" >/dev/null
          log "captured $path" ;;

        *"switch-to-configuration"*)
          action="$(printf '%s' "$cmd" \
            | grep -oE 'switch-to-configuration[[:space:]]+[a-z-]+' \
            | awk '{print $2}' | head -n1 || true)"
          [ -n "$action" ] || { log "no action in: $cmd"; exit 1; }
          # From this command, never remembered: `nixos-rebuild test` sends no nix-env --set first.
          path="$(printf '%s' "$cmd" | grep -oE '/nix/store/[^[:space:]"'"'"']+-nixos-system-[^[:space:]"'"'"'/]+' | head -n1 || true)"
          case "$path" in
            */nix/store/*nixos-system*) : ;;
            *) log "no/invalid system path: '$path' (cmd: $cmd)"; exit 1 ;;
          esac
          log "fanning out $path ($action)"
          exec ${lib.getExe fanout-deploy} "$path" "$action" ;;

        *)
          log "refusing unrecognized command: $cmd"
          exit 1 ;;
      esac
    '';
  };
in
{
  options.services.buildFanout = {
    enable = lib.mkEnableOption "build-fanout host";

    inventoryUrl = lib.mkOption {
      type = lib.types.str;
      example = "http://localhost:8080/hosts-needing-rebuild";
      description = "URL returning a JSON array of online target host/IP strings.";
    };

    cacheUrl = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      example = "http://10.0.0.1:5000";
      description = ''
        Unsigned binary cache serving this host's store, as reached from the
        laptops. They substitute the system closure from it before the ssh copy,
        which then only sends whatever the cache could not serve.
      '';
    };

    targetUser = lib.mkOption {
      type = lib.types.str;
      default = "root";
      description = "User to SSH into on the laptops (needs to run nix-env/switch).";
    };

    parallel = lib.mkOption {
      type = lib.types.int;
      default = 16;
      description = "Max concurrent host deployments.";
    };

    sshOpts = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [
        "-o"
        "BatchMode=yes"
        "-o"
        "StrictHostKeyChecking=accept-new"
      ];
      description = "Extra ssh options for reaching the laptops.";
    };

    sshKeyFile = lib.mkOption {
      type = lib.types.str;
      example = "/run/secrets/fanout-ssh-key";
      description = ''
        Private key the fanout uses to reach the laptops. Must be a path on the
        deployed host (e.g. a sops-nix secret) — do NOT use a store path, or the
        key ends up world-readable in /nix/store.
      '';
    };

    authorizedKeys = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [ ];
      description = "Operator public keys allowed to drive the fanout.";
    };
  };

  config = lib.mkIf cfg.enable {
    users.groups.deploy = { };
    users.users.deploy = {
      isSystemUser = true;
      group = "deploy";
      home = "/var/lib/fanout";
      createHome = true;
      shell = pkgs.bashInteractive;
      openssh.authorizedKeys.keys = map (
        k:
        ''command="${lib.getExe fanout-dispatch}",no-port-forwarding,no-x11-forwarding,no-agent-forwarding,no-pty ${k}''
      ) cfg.authorizedKeys;
    };

    nix.settings.trusted-users = [ "deploy" ];

    environment.systemPackages = [
      fanout-deploy
      fanout-dispatch
    ];
  };
}
