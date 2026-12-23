{ config, pkgs, admin_user, ... }: {
  imports = [
    ./disko.nix
    ../../modules
    ../../modules/teammachine
  ];

  # Only what a laptop needs.
  sops.defaultSopsFile = ../../secrets-teammachine.yaml;

  teammachine = {
    users.team = {
      languages = {
        c.enable = true;
        cpp.enable = true;
        python.enable = true;
        java.enable = true;
        kotlin.enable = true;
      };
      neovim.enable = true;
      firefox.enable = true;
      ides.enable = true;
      ides.jetbrains.enable = true;
      submit.enable = true;
      games.enable = true;
      misc-packages.enable = true;
      trackpad.enable = true;

      streams = {
        enable = true;
        encoder = "vah264enc rate-control=vbr key-int-max=12 ! h264parse";
        webcam = "/dev/video0";
      };
    };
    printer.enable = true;
    samples.enable = true;

    netboot = {
      pxe.enable = true;
      imaged.enable = true;
    };
    remoteDesktop.enable = true;

    users.${admin_user} = {
      neovim.enable = true;
      firefox.enable = true;
      trackpad.enable = true;
    };
    usbguard.enable = true;
    backup.enable = true;
  };

  hardware = {
    graphics = {
      enable = true;
      enable32Bit = true;
      extraPackages = [ pkgs.intel-media-driver ];
    };
    enableRedistributableFirmware = true;
    nvidia = {
      modesetting.enable = true;
      open = false;
      nvidiaSettings = false;
      package = config.boot.kernelPackages.nvidiaPackages.stable;

      prime = {
        intelBusId = "PCI:0:2:0";
        nvidiaBusId = "PCI:1:0:0";

        offload = {
          enable = true;
          enableOffloadCmd = true;
        };
      };
    };
  };

  services.xserver.videoDrivers = [ "nvidia" ];

  nixpkgs.config.allowUnfree = true;
  # CLion on nixos-26.11 is marked insecure until nixpkgs ships 2026.3 (nixpkgs#590447).
  nixpkgs.config.permittedInsecurePackages = [
    "clion-2026.2.4.1"
    "clion-with-plugins-2026.2.4.1"
  ];

  system.stateVersion = "25.11";
}
