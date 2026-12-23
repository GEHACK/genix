{
  config,
  lib,
  pkgs,
  ...
}:
let
  bucket = "gehack-iso";
  # Public name; the build itself writes iso/nixos-<label>-<system>.iso whatever image.fileName says.
  isoName = "teammachine.iso";
  stateDir = "/var/lib/iso-publish";

  isoPublish = pkgs.writeShellApplication {
    name = "iso-publish";
    runtimeInputs = [
      config.nix.package
      pkgs.rclone
      pkgs.coreutils
    ];
    text = ''
      # --refresh: re-resolve main instead of the cached tarball (tarball-ttl).
      out=$(nix build --refresh --print-out-paths --out-link ${stateDir}/iso \
        "github:GEHACK/genix/main#packages.x86_64-linux.teammachine-iso")

      if [ "$(cat ${stateDir}/published 2>/dev/null || true)" = "$out" ]; then
        echo "iso-publish: $out already published"
        exit 0
      fi

      iso=("$out"/iso/*.iso)
      [ -f "''${iso[0]}" ] || { echo "iso-publish: no .iso in $out/iso" >&2; exit 1; }
      echo "$(sha256sum "''${iso[0]}" | cut -d' ' -f1)  ${isoName}" > ${stateDir}/${isoName}.sha256

      for pair in "''${iso[0]}:${isoName}" "${stateDir}/${isoName}.sha256:${isoName}.sha256"; do
        rclone copyto --s3-no-check-bucket --header-upload "Cache-Control: no-cache" \
          "''${pair%%:*}" "r2:${bucket}/''${pair##*:}"
      done

      echo "$out" > ${stateDir}/published
      echo "iso-publish: published $out"
    '';
  };
in
{
  options.geproxy.isoPublish.enable = lib.mkEnableOption "rebuild of the live ISO from main and upload to R2 (iso.gehack.nl), hourly at night";

  config = lib.mkIf config.geproxy.isoPublish.enable {
    sops.secrets = {
      "iso.r2.access-key-id" = { };
      "iso.r2.secret-access-key" = { };
      "iso.r2.endpoint" = { };
    };

    sops.templates."iso-publish.env".content = ''
      RCLONE_CONFIG_R2_ACCESS_KEY_ID=${config.sops.placeholder."iso.r2.access-key-id"}
      RCLONE_CONFIG_R2_SECRET_ACCESS_KEY=${config.sops.placeholder."iso.r2.secret-access-key"}
      RCLONE_CONFIG_R2_ENDPOINT=${config.sops.placeholder."iso.r2.endpoint"}
    '';

    users.users.iso-publish = {
      isSystemUser = true;
      group = "iso-publish";
      home = stateDir;
    };
    users.groups.iso-publish = { };

    # The build runs in the nix daemon: it only gets what contest traffic leaves over.
    nix.daemonCPUSchedPolicy = "idle";
    nix.daemonIOSchedClass = "idle";

    systemd.services.iso-publish = {
      description = "Rebuild the live ISO from main and publish it to R2";
      after = [ "network-online.target" ];
      wants = [ "network-online.target" ];
      # Night only: a contest never runs then. Not Persistent, a missed run must not catch up by day.
      startAt = "*-*-* 00..05:00";
      environment = {
        RCLONE_CONFIG_R2_TYPE = "s3";
        RCLONE_CONFIG_R2_PROVIDER = "Cloudflare";
      };
      serviceConfig = {
        Type = "oneshot";
        ExecStart = lib.getExe isoPublish;
        User = "iso-publish";
        Group = "iso-publish";
        StateDirectory = "iso-publish";
        EnvironmentFile = config.sops.templates."iso-publish.env".path;
      };
    };
  };
}
