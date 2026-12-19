{
  config,
  lib,
  balloons-pkg,
  ...
}:
let
  listenHost = "127.0.0.1";
  listenPort = 8090;
  listenAddr = "${listenHost}:${toString listenPort}";
in
{
  options.geproxy.balloons.enable = lib.mkEnableOption "the balloon dispatcher as proxy site `balloons`";

  config = lib.mkIf config.geproxy.balloons.enable {
    users.users.balloons = {
      isSystemUser = true;
      group = "balloons";
    };
    users.groups.balloons = { };

    systemd.services.balloons = {
      description = "Bode — DOMjudge balloon and print-job delivery";
      after = [ "network-online.target" ];
      wants = [ "network-online.target" ];
      wantedBy = [ "multi-user.target" ];

      # Bode keeps the rest of its configuration in its database. After the
      # first deploy, enter on its settings page:
      # - DOMjudge https://judge.gehack.nl, contest `prelims`, the user and
      #   password in sops `balloons.domjudge.*`. That account needs the API
      #   reader role besides balloon access.
      # - Hidden groups `system`, `jury`, `organization`; no-first-solve group
      #   `observers`.
      # - Printer 10.0.0.11:9100, width 576.
      # - Map URL https://loom.gehack.nl/api/map-image?team_id={team_id}
      environment = {
        IP = listenHost;
        PORT = toString listenPort;
        # Not the Go version's balloons.db: that has another schema.
        STATE_DB = "/var/lib/balloons/bode.db";
      };

      serviceConfig = {
        ExecStart = lib.getExe balloons-pkg;
        User = "balloons";
        Group = "balloons";
        StateDirectory = "balloons";
        Restart = "on-failure";
        RestartSec = 5;
      };
    };

    geproxy.proxy.sites.balloons.upstream = "http://${listenAddr}";
  };
}
