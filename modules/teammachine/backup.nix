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
      pkgs.acl
      pkgs.btrfs-progs
      pkgs.coreutils
      pkgs.systemd
      pkgs.util-linux
    ];
    text = ''
      usage() {
        echo "usage: team-restore --check | --logout | --login | [--logout] /btrfs/restore/<snapshot>" >&2
        exit 1
      }
      fail() {
        echo "team-restore: $1" >&2
        exit 1
      }

      logged_in() { loginctl show-user team >/dev/null 2>&1; }
      logged_out() { ! logged_in; }
      greeter=nl.luukblankenstijn.loom.GreeterService

      wait_for() { # <seconds> <command...>
        local i
        for ((i = 0; i < $1; i++)); do
          "''${@:2}" >/dev/null 2>&1 && return 0
          sleep 1
        done
        return 1
      }

      logout=
      case "''${1:-}" in
      --check)
        logged_out || fail "team is logged in, log out first"
        exit 0
        ;;
      --login)
        logged_in && exit 0
        if wait_for 30 busctl --system status "$greeter" \
          && busctl --system call "$greeter" /nl/luukblankenstijn/loom/GreeterService "$greeter" Login \
          && wait_for 30 logged_in; then
          exit 0
        fi
        fail "the greeter did not log team in"
        ;;
      --logout)
        logout=1
        shift
        ;;
      "")
        usage
        ;;
      esac

      received="''${1:-}"
      if [ -z "$logout" ]; then
        logged_out || fail "team is logged in, log out first"
      fi
      if [ -n "$received" ]; then
        [ -d "$received" ] || fail "$received does not exist"
        owner=$(stat -c %u "$received")
        uid=$(id -u team)
        [ "$owner" = "$uid" ] || fail "$received belongs to uid $owner, team is uid $uid here"
      fi

      back_to_greeter() {
        mountpoint -q /home/team || mount /home/team || echo "team-restore: could not mount /home/team" >&2
        systemctl start greetd
      }
      trap back_to_greeter EXIT

      # Also without a session, so that nobody logs in halfway.
      systemctl stop greetd
      loginctl terminate-user team 2>/dev/null || true
      if ! wait_for 10 logged_out; then
        # GNOME can sit out its stop timeout of 90 seconds; its files are replaced anyway.
        loginctl kill-user team --signal=SIGKILL 2>/dev/null || true
        wait_for 30 logged_out || fail "the team session does not end"
      fi
      [ -n "$received" ] || exit 0

      shopt -s nullglob
      old=(/btrfs/team.replaced-* /btrfs/snapshots/team.*)
      [ ! -e /btrfs/team.new ] || btrfs subvolume delete /btrfs/team.new
      btrfs subvolume snapshot "$received" /btrfs/team.new
      # -R: a session leaves mounts such as .gvfs behind in the home folder.
      systemctl stop home-manager-team.service
      umount -R /home/team
      replaced="/btrfs/team.replaced-$(date +%Y%m%dT%H%M%S)"
      mv /btrfs/team "$replaced"
      mv /btrfs/team.new /btrfs/team
      mount /home/team
      systemctl start home-manager-team.service \
        || echo "team-restore: home-manager failed, see journalctl -u home-manager-team" >&2
      # Admins can get the old files back; an ACL, as they are the team's own.
      setfacl -R -m g:wheel:rX "$replaced" \
        || echo "team-restore: admins need sudo to read $replaced" >&2
      # --recursive: a team can make subvolumes in its home folder.
      btrfs subvolume delete --recursive "''${old[@]}" "$received" \
        || echo "team-restore: could not delete all old copies in /btrfs" >&2
      echo "team-restore: /home/team is restored from $(basename "$received")" >&2
    '';
  };
in
{
  options.teammachine.backup.enable = lib.mkEnableOption "the commands geproxy uses to pull /home/team backups from this machine and restore them";

  config = lib.mkIf config.teammachine.backup.enable {
    # The old files a restore sets aside, maybe another team's, and the backup
    # snapshots live here: not for the team. /home/team is mounted on its own.
    systemd.tmpfiles.rules = [ "z /btrfs 0750 root wheel -" ];

    environment.systemPackages = [
      teamRestore
      pkgs.btrfs-progs
      pkgs.zstd
    ];
  };
}
