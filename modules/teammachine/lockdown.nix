_: {
  security.polkit.extraConfig = ''
    polkit.addRule(function(action, subject) {
      var denied = [
        "org.freedesktop.login1.power-off",
        "org.freedesktop.login1.reboot",
        "org.freedesktop.login1.halt",
        "org.freedesktop.login1.suspend",
        "org.freedesktop.login1.hibernate",
        "org.freedesktop.login1.hybrid-sleep",
        "org.freedesktop.login1.set-reboot",
        "org.freedesktop.udisks2."
      ];
      if (subject.user === "root") {
        return polkit.Result.NOT_HANDLED;
      }
      for (var i = 0; i < denied.length; i++) {
        if (action.id.indexOf(denied[i]) === 0) {
          return polkit.Result.NO;
        }
      }
      return polkit.Result.NOT_HANDLED;
    });
  '';

  services.logind.settings.Login.HandlePowerKey = "ignore";

  programs.dconf.profiles.user.databases = [
    {
      settings = {
        "org/gnome/settings-daemon/plugins/power".power-button-action = "nothing";
        "org/gnome/desktop/media-handling" = {
          automount = false;
          automount-open = false;
          autorun-never = true;
        };
        "org/gnome/desktop/lockdown".disable-log-out = true;
      };
    }
  ];
}
