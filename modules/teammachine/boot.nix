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
        users.admin.hashedPassword = "grub.pbkdf2.sha512.10000.B4C37F32A798F7C2B86A552D7A1AC133067D64D6D448B1714CFE2B712E55C9E7417DD7388AB6331602D3FADB873529BE2B91A46F6EA7AFDBB45FC9FC83042A89.7F485F4E4880D7AD8E044BF22A1EBF66B225096B6B6D9F241A855DE62344757F6EE2E396C0057DF1C0AEFA26F1D1083D6B9C69560CCB184BACC637380B9D94D3";
        backgroundColor = "#034638";
        splashImage = ../../assets/boot.png;
      };
    };
  };
}
