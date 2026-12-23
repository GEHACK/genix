{
  config,
  pkgs,
  lib,
  ...
}:
let
  cfg = config.teammachine.ides;
  langs = config.teammachine.languages;
  jetbrains = import ./jetbrains-ides.nix pkgs;

  clionKeyDir = ".config/JetBrains/CLion${lib.versions.majorMinor jetbrains.clion.version}";
  clionKeySecret = "/run/secrets/clion-license-key";

  writeClionKey = pkgs.writeShellScript "write-clion-key" ''
    set -euo pipefail
    if [ ! -r ${clionKeySecret} ] || [ ! -s ${clionKeySecret} ]; then
      exit 0
    fi
    umask 077
    install -d -m 700 "$1"
    {
      printf '\xFF\xFF'
      printf '<certificate-key>\n%s' "$(cat ${clionKeySecret})" \
        | ${pkgs.glibc.bin}/bin/iconv -f UTF-8 -t UCS2 -
    } > "$1/clion.key"
  '';

  ideaVimOff = pkgs.writeShellScript "jetbrains-ideavim-off" ''
    set -euo pipefail
    for dir in "$@"; do
      d="$HOME/$dir"
      [ -e "$d/.ideavim-seeded" ] && continue
      install -d "$d"
      f="$d/disabled_plugins.txt"
      if [ -s "$f" ] && [ -n "$(tail -c1 "$f")" ]; then
        echo >> "$f"
      fi
      grep -qx IdeaVIM "$f" 2>/dev/null || echo IdeaVIM >> "$f"
      touch "$d/.ideavim-seeded"
    done
  '';

  jetbrainsConfigDirs =
    lib.optional langs.python.enable ".config/JetBrains/PyCharm${lib.versions.majorMinor jetbrains.pycharm.version}"
    ++ lib.optional (langs.java.enable || langs.kotlin.enable) ".config/JetBrains/IntelliJIdea${lib.versions.majorMinor jetbrains.idea.version}"
    ++ lib.optional langs.cpp.enable clionKeyDir;

  pycharmAutoDetect = pkgs.buildFHSEnv {
    name = "pycharm-with-python";

    targetPkgs = pkgs: [
      jetbrains.pycharm
      pkgs.python3
    ];

    runScript = "pycharm";

    extraInstallCommands = ''
      mkdir -p $out/bin $out/share/applications

      if [ -d ${jetbrains.pycharm}/share/icons ]; then
        ln -s ${jetbrains.pycharm}/share/icons $out/share/icons
      fi
      if [ -d ${jetbrains.pycharm}/share/pixmaps ]; then
        ln -s ${jetbrains.pycharm}/share/pixmaps $out/share/pixmaps
      fi

      cp ${jetbrains.pycharm}/share/applications/*.desktop $out/share/applications/
      chmod +w $out/share/applications/*.desktop

      sed -i "s|Exec=pycharm|Exec=$out/bin/pycharm-with-python|g" $out/share/applications/*.desktop
      sed -i "s|Exec=${jetbrains.pycharm}/bin/pycharm|Exec=$out/bin/pycharm-with-python|g" $out/share/applications/*.desktop
    '';
  };
in
{
  options.teammachine.ides = {
    enable = lib.mkEnableOption "graphical editors and IDEs";
    jetbrains.enable = lib.mkEnableOption "JetBrains IDEs (PyCharm/IDEA/CLion)";
  };

  config = lib.mkIf cfg.enable {
    home.packages =
      # Lightweight editors, always present when IDEs are enabled.
      (with pkgs; [
        vim-full
        nano
        emacs
        gedit
        geany
        xterm
      ])
      ++ lib.optionals (langs.python.enable && cfg.jetbrains.enable) [ pycharmAutoDetect ]
      ++ lib.optionals ((langs.java.enable || langs.kotlin.enable) && cfg.jetbrains.enable) [ jetbrains.idea ]
      ++ lib.optionals (langs.cpp.enable && cfg.jetbrains.enable) [ jetbrains.clion ]
      ++ lib.optionals langs.java.enable [
        # Same nixpkgs as the contest JDK: its GTK/WebKit libraries load into that JVM and must match its glibc.
        ((pkgs.toolchainPkgs.eclipses.override { jdk = pkgs.contestToolchain.jdk; }).eclipse-java.overrideAttrs
          (old: {
            # The system Mesa driver needs a newer glibc than this Eclipse runs on.
            buildCommand = old.buildCommand + ''
              wrapProgram $out/bin/eclipse \
                --set __EGL_VENDOR_LIBRARY_FILENAMES ${pkgs.toolchainPkgs.mesa}/share/glvnd/egl_vendor.d/50_mesa.json \
                --set GBM_BACKENDS_PATH ${pkgs.toolchainPkgs.mesa}/lib/gbm
            '';
          })
        )
        (pkgs.netbeans.override { jdk21 = pkgs.contestToolchain.jdk; })
      ]
      ++ lib.optionals langs.cpp.enable [ pkgs.codeblocksFull ]
      ++ lib.optionals langs.c.enable [ pkgs.codeblocksFull ];

    home.activation =
      lib.optionalAttrs cfg.jetbrains.enable {
        jetbrainsIdeaVimOff = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
          run ${ideaVimOff} ${lib.escapeShellArgs jetbrainsConfigDirs}
        '';
      }
      // lib.optionalAttrs (langs.cpp.enable && cfg.jetbrains.enable) {
        clionLicense = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
          run ${writeClionKey} "$HOME/${clionKeyDir}"
        '';
      };
  };
}
