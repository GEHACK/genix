{ config, lib, pkgs, ... }:
let
  cfg = config.utility.guest;
  uid = 1100;
  home = "/home/guest";
in
{
  options.utility.guest.enable = lib.mkEnableOption "a passwordless, non-persistent guest desktop user";

  config = lib.mkIf cfg.enable {
    # Empty passwd field: local (GDM/tty) login without a prompt; SSH, su and sudo refuse it.
    users.users.guest = {
      isNormalUser = true;
      inherit uid home;
      description = "Guest";
      hashedPassword = "";
    };

    # Home lives in RAM: gone at reboot.
    fileSystems.${home} = {
      device = "tmpfs";
      fsType = "tmpfs";
      options = [
        "size=2G"
        "mode=0700"
        "uid=${toString uid}"
        "gid=100"
        "nosuid"
        "nodev"
      ];
    };

    # Wipe at logout: kill guest's leftover processes so logind stops user@1100,
    # then empty the home (keeping the tmpfs root).
    services.logind.settings.Login = {
      KillUserProcesses = true;
      KillOnlyUsers = "guest";
    };
    systemd.services."user@${toString uid}" = {
      overrideStrategy = "asDropin";
      enableDefaultPath = false;
      serviceConfig.ExecStopPost = "+${lib.getExe' pkgs.findutils "find"} ${home} -mindepth 1 -delete";
    };

    programs.firefox.enable = true;

    # The WiFi profile holds a sops-managed PSK: guest may use it, not read or change it.
    security.polkit.extraConfig = ''
      polkit.addRule(function(action, subject) {
        if (action.id.indexOf("org.freedesktop.NetworkManager.") === 0 &&
            subject.user === "guest") {
          return polkit.Result.NO;
        }
      });
    '';
  };
}
