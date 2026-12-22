_: {
  imports = [ ./splash.nix ];

  boot = {
    initrd = {
      kernelModules = [ "i915" ];
    };

    loader = {
      systemd-boot.enable = false;
      grub = {
        enable = true;
        efiSupport = true;
        efiInstallAsRemovable = true;
        timeoutStyle = "hidden"; #If this option is set to ‘countdown’ or ‘hidden’ […] and ESC or F4 are pressed, or SHIFT is held down during that time, it will display the menu and wait for input.
        devices = [ "nodev" ];
        backgroundColor = "#034638";
        splashImage = ../../assets/boot.png;
      };
    };
  };
}
