{
  config,
  lib,
  stoelendans-pkg,
  ...
}:
let
  listenHost = "127.0.0.1";
  listenPort = 8091;
  backups = lib.getExe config.geproxy.backups.package;
in
{
  options.geproxy.stoelendans.enable = lib.mkEnableOption "Stoelendans, the website to move a team to another seat or roll it back, as proxy site `stoelendans`";

  config = lib.mkIf config.geproxy.stoelendans.enable {
    assertions = [
      {
        assertion = config.geproxy.backups.enable;
        message = "geproxy.stoelendans needs geproxy.backups.enable";
      }
    ];

    # One `name:argon2id-hash` line per person.
    sops.secrets."stoelendans.accounts".restartUnits = [ "stoelendans.service" ];

    users.users.stoelendans = {
      isSystemUser = true;
      group = "stoelendans";
    };
    users.groups.stoelendans = { };

    systemd.services.stoelendans = {
      description = "Stoelendans — move and roll back contest teams";
      after = [ "network-online.target" ];
      wants = [ "network-online.target" ];
      wantedBy = [ "multi-user.target" ];

      environment = {
        IP = listenHost;
        PORT = toString listenPort;
        ACCOUNTS_FILE = "%d/accounts";
        LOOM_TOKEN_FILE = "%d/loom-token";
        BACKUPS_COMMAND = backups;
        BACKUPS_ADMIN_COMMAND = "/run/wrappers/bin/sudo -n ${backups}";
      };

      # No hardening that sets NoNewPrivileges: sudo would stop working.
      serviceConfig = {
        ExecStart = lib.getExe stoelendans-pkg;
        LoadCredential = [
          "accounts:${config.sops.secrets."stoelendans.accounts".path}"
          "loom-token:${config.sops.secrets."loom.authToken".path}"
        ];
        User = "stoelendans";
        Group = "stoelendans";
        Restart = "on-failure";
        RestartSec = 5;
        # A deploy restarts the website; the `backups` commands it started go on.
        KillMode = "process";
      };
    };

    # Only what changes a machine needs root (the fanout key); reading does not.
    security.sudo.extraRules = [
      {
        users = [ "stoelendans" ];
        commands =
          map
            (action: {
              command = "${backups} ${action} *";
              options = [ "NOPASSWD" ];
            })
            [
              "move"
              "rollback"
              "now"
              "assign"
            ];
      }
    ];

    geproxy.proxy.sites.stoelendans.upstream = "http://${listenHost}:${toString listenPort}";
  };
}
