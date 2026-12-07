{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.violations;
  station = cfg.role == "station";

  package = pkgs.writers.writePython3Bin "gehack-violations" {
    flakeIgnore = [ "E501" ];
  } (builtins.readFile ./violations.py);
in
{
  options.violations = {
    enable = lib.mkEnableOption "contest violation events in the journal, read from the firewall, USBGuard, audit and login logs";

    role = lib.mkOption {
      type = lib.types.enum [
        "station"
        "router"
      ];
      description = "`station`: a teammachine reporting its own contestant. `router`: geproxy reporting contest-subnet traffic it drops.";
    };

    loomUrl = lib.mkOption {
      type = lib.types.str;
      example = "https://loom.gehack.nl";
      description = "Base URL; `<loomUrl>/api/team-info/<ip>` maps an address to the seated team.";
    };

    teamUser = lib.mkOption {
      type = lib.types.str;
      default = "team";
    };
  };

  config = lib.mkIf cfg.enable (
    lib.mkMerge [
      {
        systemd.services.gehack-violations = {
          description = "Report contest violations to the journal";
          wantedBy = [ "multi-user.target" ];
          after = [ "systemd-journald.service" ] ++ lib.optional station "gehack-violations-audit.service";
          wants = lib.optional station "gehack-violations-audit.service";
          path = [ config.systemd.package ];
          environment.SSL_CERT_FILE = "/etc/ssl/certs/ca-certificates.crt";
          serviceConfig = {
            ExecStart = "${package}/bin/gehack-violations ${
              lib.escapeShellArgs [
                "--role"
                cfg.role
                "--team-user"
                cfg.teamUser
                "--loom-url"
                cfg.loomUrl
                "--state-dir"
                "/var/lib/gehack-violations"
              ]
            }";
            DynamicUser = true;
            SupplementaryGroups = [ "systemd-journal" ];
            StateDirectory = "gehack-violations";
            SyslogIdentifier = "gehack-violations";
            Restart = "always";
            RestartSec = "2s";
          };
        };
      }

      (lib.mkIf station {
        # No auditd and no rules of its own: this only loads an empty rule set with `-e 1`.
        # Records reach the journal through systemd-journald-audit.socket.
        security.audit.enable = true;

        systemd.services.gehack-violations-audit = {
          description = "Audit rules for contest violations";
          after = [ "audit-rules-nixos.service" ];
          requires = [ "audit-rules-nixos.service" ];
          partOf = [ "audit-rules-nixos.service" ];
          wantedBy = [ "multi-user.target" ];
          path = [
            config.security.audit.package
            pkgs.coreutils
          ];
          serviceConfig = {
            Type = "oneshot";
            RemainAfterExit = true;
          };
          # Added at runtime: the uid is assigned at activation, and the exe filter
          # needs the real file behind the `nix` symlink.
          script = ''
            set -eu
            uid=$(id -u ${lib.escapeShellArg cfg.teamUser})
            nix=$(readlink -f ${lib.getExe' config.nix.package "nix"})
            auditctl -D -k gehack-privesc
            auditctl -D -k gehack-nix
            for arch in b64 b32; do
              auditctl -a always,exit -F arch=$arch -S execve,execveat -F auid=$uid -F euid=0 -k gehack-privesc
              auditctl -a always,exit -F arch=$arch -S execve,execveat -F auid=$uid -F exe="$nix" -k gehack-nix
            done
          '';
        };
      })
    ]
  );
}
