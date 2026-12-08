{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.teammachine.typingStats;
  dir = "/run/typing-stats";
  python = pkgs.python3.withPackages (ps: [ ps.evdev ]);
in
{
  options.teammachine.typingStats.enable =
    lib.mkEnableOption "keystroke counters (never key codes or text) exported through node exporter's textfile collector";

  config = lib.mkIf cfg.enable {
    systemd.services.typing-stats = {
      description = "Count key presses for Grafana";
      wantedBy = [ "multi-user.target" ];
      before = [ "prometheus-node-exporter.service" ];
      serviceConfig = {
        ExecStart = "${python.interpreter} ${./assets/typing-stats.py} ${dir}";
        Restart = "always";
        DynamicUser = true;
        SupplementaryGroups = [ "input" ];
        RuntimeDirectory = "typing-stats";
        RuntimeDirectoryMode = "0755";
        DevicePolicy = "closed";
        DeviceAllow = [ "char-input rw" ];
        PrivateNetwork = true;
        PrivateTmp = true;
        ProtectSystem = "strict";
        ProtectHome = true;
        NoNewPrivileges = true;
        CapabilityBoundingSet = "";
        RestrictAddressFamilies = "AF_UNIX";
        SystemCallFilter = [ "@system-service" ];
      };
    };

    services.prometheus.exporters.node.extraFlags = [ "--collector.textfile.directory=${dir}" ];
  };
}
