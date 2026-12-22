# The live image's boot menu: the EUC name and artwork instead of the NixOS ones.
{ config, pkgs, ... }:
let
  art = ../../assets/boot.png;
in
{
  system.nixos.distroName = "ICPC EUC";

  isoImage = {
    appendToMenuLabel = "";

    # UEFI. The menu sits above the artwork.
    grubTheme = pkgs.runCommand "euc-grub-theme" { } ''
      mkdir $out
      cp ${art} $out/background.png
      cp ${./grub-theme.txt} $out/theme.txt
    '';

    # BIOS. syslinux does not scale, so the artwork has to match MENU RESOLUTION.
    splashImage = pkgs.runCommand "boot-800x600.png" { nativeBuildInputs = [ pkgs.imagemagick ]; } ''
      magick ${art} -resize 800x600 -background '#034638' -gravity center -extent 800x600 PNG24:$out
    '';
    syslinuxTheme = ''
      MENU TITLE ${config.system.nixos.distroName}
      MENU RESOLUTION 800 600
      MENU CLEAR
      MENU ROWS 6
      MENU VSHIFT 0
      MENU CMDLINEROW -4
      MENU TIMEOUTROW -3
      MENU TABMSGROW  -2
      MENU HELPMSGROW -1
      MENU HELPMSGENDROW -1
      MENU MARGIN 0

      #                                FG:AARRGGBB  BG:AARRGGBB   shadow
      MENU COLOR BORDER       30;44      #00000000    #00000000   none
      MENU COLOR SCREEN       37;40      #FFFFFFFF    #00000000   none
      MENU COLOR TABMSG       31;40      #80FFFFFF    #00000000   none
      MENU COLOR TIMEOUT      1;37;40    #FFFFFFFF    #00000000   none
      MENU COLOR TIMEOUT_MSG  37;40      #FFFFFFFF    #00000000   none
      MENU COLOR CMDMARK      1;36;40    #FFFFFFFF    #00000000   none
      MENU COLOR CMDLINE      37;40      #FFFFFFFF    #00000000   none
      MENU COLOR TITLE        1;36;44    #FFFFFFFF    #00000000   none
      MENU COLOR UNSEL        37;44      #FFFFFFFF    #00000000   none
      MENU COLOR SEL          7;37;40    #FF034638    #FFFCC419   none
    '';
  };
}
