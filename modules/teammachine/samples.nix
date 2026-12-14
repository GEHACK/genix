{
  config,
  lib,
  pkgs,
  dj_url,
  ...
}:
let
  cfg = config.teammachine.samples;
  dest = "${config.users.users.team.home}/Desktop/samps";
  url = "${dj_url}/api/v4/contests/__CONTEST__/samples.zip";

  deliver-samples = pkgs.writeShellApplication {
    name = "deliver-samples";
    runtimeInputs = with pkgs; [
      curl
      unzip
      coreutils
    ];
    text = ''
      dest=${lib.escapeShellArg dest}
      zip="$(mktemp)"
      trap 'rm -f "$zip"' EXIT

      # Spread ~100 simultaneous triggers over a few seconds; DOMjudge builds the zip per request.
      sleep "$((RANDOM % 10))"

      if ! curl --fail --silent --show-error --location \
             --retry 5 --retry-connrefused --max-time 120 \
             -o "$zip" ${lib.escapeShellArg url}; then
        echo "deliver-samples: download failed; a 404 means the contest has not started, a 401 that this machine's IP is not bound to a team in DOMjudge" >&2
        exit 1
      fi

      mkdir -p "$dest"
      unzip -n -q "$zip" -d "$dest"
      echo "deliver-samples: unpacked into $dest"
    '';
  };
in
{
  options.teammachine.samples.enable = lib.mkEnableOption ''
    the `deliver-samples` unit. It is never started automatically. At contest start, send
    `systemctl start --no-block deliver-samples` to the team stations from the loom
    dashboard; each one unpacks the contest's DOMjudge samples.zip into ~team/Desktop/samps
  '';

  config = lib.mkIf cfg.enable {
    systemd.services.deliver-samples = {
      description = "Unpack the contest samples from DOMjudge into the team's Desktop";
      wants = [ "network-online.target" ];
      after = [ "network-online.target" ];
      serviceConfig = {
        Type = "oneshot";
        User = "team";
        PrivateTmp = true;
        ExecStart = lib.getExe deliver-samples;
      };
    };
  };
}
