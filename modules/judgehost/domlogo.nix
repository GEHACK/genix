{
  config,
  lib,
  pkgs,
  ...
}:
let
  domlogo = pkgs.stdenv.mkDerivation {
    pname = "domlogo";
    version = "0.1.0";
    dontUnpack = true;

    nativeBuildInputs = [ pkgs.autoPatchelfHook ];
    buildInputs = [ pkgs.stdenv.cc.cc.lib ];

    appendRunpaths = [
      (lib.makeLibraryPath (
        with pkgs;
        [
          libglvnd
          wayland
          libxkbcommon
          xorg.libX11
          xorg.libxcb
          xorg.libXcursor
          xorg.libXi
          xorg.libXrender
        ]
      ))
    ];

    installPhase = ''
      install -Dm755 ${../../assets/domlogo} $out/bin/domlogo
    '';

    meta.mainProgram = "domlogo";
  };

  firstCore = toString (builtins.head config.judgehost.cores);
in
{
  environment.systemPackages = [ domlogo ];

  # Allow the desktop user to read restapi.secret (mode 0640, group domjudge)
  # and judgedaemon logs under /var/lib/domjudge-judgehost-*/log/.
  users.users.gehack.extraGroups = [ "domjudge" ];

  # domlogo expects --work-dir to contain etc/restapi.secret, domlogo-files/ and output/log/.
  systemd.tmpfiles.rules = [
    "d /var/lib/domlogo 0755 root root -"
    "d /var/lib/domlogo/etc 0755 root root -"
    "d /var/lib/domlogo/domlogo-files 0755 gehack domjudge -"
    "d /var/lib/domlogo/output 0755 root root -"
    "L+ /var/lib/domlogo/etc/restapi.secret - - - - ${config.sops.templates."judgehost-restapi".path}"
    "L+ /var/lib/domlogo/output/log - - - - /var/lib/domjudge-judgehost-${firstCore}/log"
  ];

  # Log in automatically to GNOME Wayland and launch domlogo fullscreen on startup.
  services.displayManager.autoLogin = {
    enable = true;
    user = "gehack";
  };

  environment.etc."xdg/autostart/domlogo.desktop".text = ''
    [Desktop Entry]
    Type=Application
    Name=DOMlogo
    Exec=${lib.getExe domlogo} --work-dir /var/lib/domlogo
  '';
}
