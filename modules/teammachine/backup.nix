{
  config,
  lib,
  pkgs,
  ...
}:
let
  teamRestore = pkgs.writeShellApplication {
    name = "team-restore";
    runtimeInputs = [
      pkgs.btrfs-progs
      pkgs.coreutils
      pkgs.systemd
      pkgs.util-linux
    ];
    text = ''
      if loginctl show-user team >/dev/null 2>&1; then
        echo "team-restore: team is logged in, log out first" >&2
        exit 1
      fi
      if [ "''${1:-}" = --check ]; then
        exit 0
      fi

      received="''${1:?usage: team-restore --check | /btrfs/restore/<snapshot>}"
      [ -d "$received" ] || { echo "team-restore: $received does not exist" >&2; exit 1; }

      shopt -s nullglob
      umount /home/team
      for old in /btrfs/team.replaced-* /btrfs/snapshots/team.*; do
        btrfs subvolume delete "$old"
      done
      mv /btrfs/team "/btrfs/team.replaced-$(date +%Y%m%dT%H%M%S)"
      btrfs subvolume snapshot "$received" /btrfs/team
      btrfs subvolume delete "$received"
      mount /home/team
      echo "team-restore: /home/team is restored from $(basename "$received")" >&2
    '';
  };
in
{
  options.teammachine.backup.enable = lib.mkEnableOption "the commands geproxy uses to pull /home/team backups from this machine and restore them";

  config = lib.mkIf config.teammachine.backup.enable {
    environment.systemPackages = [
      teamRestore
      pkgs.btrfs-progs
      pkgs.zstd
    ];
  };
}
