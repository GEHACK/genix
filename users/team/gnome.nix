{ lib, ... }: 
let
  mkTuple = lib.hm.gvariant.mkTuple;
  mkUint32 = lib.hm.gvariant.mkUint32;
  
  activeKeyboards = [ 
    "us" 
    "nl"
    "us+dvorak"
    "us+dvp"
    "be"
    # Right now, most are disabled
    # "de"
    # "fr"
    # "be"
    # "es"
    # "it"
    # "pt"
    # "gr"
    # "se"
    # "dk"
    # "fi"
    # "ee"
    # "lv"
    # "lt"
    # "pl"
    # "cz"
    # "sk"
    # "hu"
    # "ro"
    # "bg"
    # "hr"
    # "si"
  ];

  # This automatically wraps each layout in the ["xkb", "layout"] tuple format
  gnomeInputSources = builtins.map (layout: mkTuple [ "xkb" layout ]) activeKeyboards;
in 
{
  xdg.desktopEntries = { 
    "cups" = {
      name = "Manage Printing";
      noDisplay = true;
      exec = "xdg-open http://localhost:631/";
      type = "Application";
    };
  };
  dconf = {
    enable = true;
    settings = {
      "org/gnome/desktop/background" = {
        picture-uri = "file://${../../assets/wallpaper.jpeg}";
        picture-uri-dark = "file://${../../assets/wallpaper.jpeg}";
      };
      "org/gnome/shell" = {
        favorite-apps = ["firefox.desktop"];
        disable-user-extensions = true;
        enabled-extensions = [];
      };
      "org/gnome/desktop/input-sources" = {
        sources = gnomeInputSources;
      };
      "org/gnome/desktop/notifications" = {
        show-banners = false;
        show-in-lock-screen = false;
      };
      "org/gnome/desktop/session".idle-delay = mkUint32 0;
      "org/gnome/desktop/screensaver".lock-enabled = false;
      "org/gnome/desktop/lockdown".disable-lock-screen = true;
      "org/gnome/settings-daemon/plugins/power" = {
        idle-dim = false;
        sleep-inactive-ac-type = "nothing";
        sleep-inactive-battery-type = "nothing";
      };
      "org/gnome/settings-daemon/plugins/housekeeping".donation-reminder-enabled = false;
    };
  };
}