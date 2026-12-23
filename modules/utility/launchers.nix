{
  config,
  lib,
  pkgs,
  cds_port,
  admin_user,
  ...
}:
let
  cfg = config.utility;
  secrets = config.sops.secrets;
  contestUrl = "${cfg.presentation.cdsUrl}/api/contests/${cfg.presentation.contestId}";

  scoreboard = pkgs.writeShellScriptBin "scoreboard" ''
    USERNAME=$(cat ${secrets."cds.presentation-client.username".path})
    PASSWORD=$(cat ${secrets."cds.presentation-client.password".path})

    exec ${lib.getExe pkgs.icpc-presentation} "${contestUrl}" "$USERNAME" "$PASSWORD"
  '';

  # The CDS image creates the presAdmin and admin accounts with these fixed
  # usernames. The resolver presenter needs admin to see judgements made
  # during the freeze; extra arguments such as --speed are passed through.
  presadmin = pkgs.writeShellScriptBin "presadmin" ''
    PASSWORD=$(cat ${secrets."cds.presadmin.password".path})

    exec ${lib.getExe pkgs.icpc-presentation-admin} "${cfg.presentation.cdsUrl}" presAdmin "$PASSWORD"
  '';

  resolver = pkgs.writeShellScriptBin "resolver" ''
    PASSWORD=$(cat ${secrets."cds.admin.password".path})

    exec ${lib.getExe pkgs.icpc-resolver} "${contestUrl}" admin "$PASSWORD" "$@"
  '';

  # The CDS image creates the analyst account `live` with the
  # cds.analyst.password secret. Extra arguments such as --display are passed
  # through.
  coachview = pkgs.writeShellScriptBin "coachview" ''
    PASSWORD=$(cat ${secrets."cds.analyst.password".path})

    exec ${lib.getExe pkgs.icpc-coachview} "${contestUrl}" live "$PASSWORD" "$@"
  '';

  # Chromium ignores --kiosk under ozone-wayland; --app is what drops the tab
  # strip and omnibox. The profile lives in the runtime dir, so every login
  # starts clean with no crash-restore prompts.
  balloons = pkgs.writeShellScriptBin "balloons" ''
    exec ${lib.getExe pkgs.chromium} \
      --app="${cfg.balloons.url}" \
      --start-fullscreen \
      --ozone-platform=wayland \
      --user-data-dir="$XDG_RUNTIME_DIR/balloons-chromium" \
      --no-first-run \
      --no-default-browser-check \
      --disable-session-crashed-bubble \
      --disable-features=Translate \
      --password-store=basic
  '';

  presentation-launcher = pkgs.makeDesktopItem {
    name = "gehack-presentation";
    desktopName = "Scoreboard Presentation";
    comment = "ICPC presentation client connected to the CDS";
    exec = lib.getExe scoreboard;
    icon = "video-display";
    categories = [ "Utility" ];
  };

  presadmin-launcher = pkgs.makeDesktopItem {
    name = "gehack-presadmin";
    desktopName = "Presentation Admin";
    comment = "Control the ICPC presentation clients through the CDS";
    exec = lib.getExe presadmin;
    icon = "preferences-desktop-display";
    categories = [ "Utility" ];
  };

  resolver-launcher = pkgs.makeDesktopItem {
    name = "gehack-resolver";
    desktopName = "Resolver";
    comment = "ICPC resolver presenting the final standings from the CDS";
    exec = lib.getExe resolver;
    icon = "starred";
    categories = [ "Utility" ];
  };

  coachview-launcher = pkgs.makeDesktopItem {
    name = "gehack-coachview";
    desktopName = "Coach View";
    comment = "Watch a team's desktop and webcam through the CDS";
    exec = lib.getExe coachview;
    icon = "camera-video";
    categories = [ "Utility" ];
  };

  balloons-launcher = pkgs.makeDesktopItem {
    name = "gehack-balloons";
    desktopName = "Balloons";
    comment = "Balloon runner dashboard";
    exec = lib.getExe balloons;
    icon = "emblem-favorite";
    categories = [ "Utility" ];
  };
in
{
  options.utility = {
    presentation = {
      cdsUrl = lib.mkOption {
        type = lib.types.str;
        default = "https://cds.gehack.nl";
        description = "Base URL of the Contest Data Server, without trailing slash.";
      };

      contestId = lib.mkOption {
        type = lib.types.str;
        default = "__CONTEST__";
        description = ''
          CDS contest id the presentation client connects to. The default is a
          placeholder that geproxy's contest-placeholder middleware rewrites to the
          contest id declared in flake.nix, so the machine never needs a rebuild
          between contests.

          The middleware is a replacePathRegex, so the placeholder is substituted
          in the request path only. A query string reaches DOMjudge verbatim.
        '';
      };
    };

    balloons.url = lib.mkOption {
      type = lib.types.str;
      default = "https://balloons.gehack.nl";
      description = "Page the Balloons launcher opens full screen.";
    };
  };

  config = {
    sops.secrets = {
      "cds.presentation-client.username".owner = admin_user;
      "cds.presentation-client.password".owner = admin_user;
      "cds.presadmin.password".owner = admin_user;
      "cds.admin.password".owner = admin_user;
      "cds.analyst.password" = {
        owner = admin_user;
        group = "coachview";
        mode = "0440";
      };
    };

    users.groups.coachview = { };

    # Admin tools are installed for the admin user only, so the guest account neither
    # sees nor can start them. On PATH as `scoreboard`, `presadmin`, `resolver`
    # and `balloons`.
    users.users = lib.mkMerge [
      {
        ${admin_user}.packages = [
          scoreboard
          presadmin
          resolver
          balloons
          presentation-launcher
          presadmin-launcher
          resolver-launcher
          balloons-launcher
        ];
      }
      (lib.mkIf config.utility.guest.enable { guest.extraGroups = [ "coachview" ]; })
    ];

    environment.systemPackages = [
      coachview
      coachview-launcher
    ];

    # GNOME has no desktop icons, so the launchers are pinned to the dash. The
    # system default is what the guest gets; the admin user overrides it.
    programs.dconf.profiles.user.databases = [
      {
        settings."org/gnome/shell".favorite-apps = [
          "gehack-coachview.desktop"
          "firefox.desktop"
        ];
      }
    ];

    home-manager.users.${admin_user}.dconf.settings."org/gnome/shell".favorite-apps = [
      "gehack-presentation.desktop"
      "gehack-presadmin.desktop"
      "gehack-resolver.desktop"
      "gehack-coachview.desktop"
      "gehack-balloons.desktop"
      "firefox.desktop"
      "org.gnome.Terminal.desktop"
      "org.gnome.Nautilus.desktop"
    ];
  };
}
