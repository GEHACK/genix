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
        users.admin.hashedPassword = "grub.pbkdf2.sha512.10000.9322CC4915C457EFEC762F98CF309DD6E3FD57BF9D509A3649FC1BB1DF163C54E5FDEF0ABF51704064E2331E12A42E7C1F63DB2FC47D498BBE8B2822D46E3E2E.CD56121D527303D1679B98209FD88F698665C99B771F3E6BB458EDAF574B3696EA1B5E20E412295C0B07F53144C52C25D7B0564BC90E7662EB6042BC4AC97421";
        backgroundColor = "#034638";
        splashImage = ../../assets/boot.png;
      };
    };
  };
}
