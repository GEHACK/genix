{ config, lib, ... }:
let
  cfg = config.utility.wifi;
in
{
  options.utility.wifi.enable = lib.mkEnableOption "the iotroam campus WiFi profile";

  config = lib.mkIf cfg.enable {
    sops.secrets."iotroam.psk" = { };

    sops.templates."iotroam.env" = {
      content = "IOTROAM_PSK=${config.sops.placeholder."iotroam.psk"}\n";
      restartUnits = [ "NetworkManager-ensure-profiles.service" ];
    };

    networking.networkmanager.ensureProfiles = {
      environmentFiles = [ config.sops.templates."iotroam.env".path ];
      profiles.iotroam = {
        connection = {
          id = "iotroam";
          type = "wifi";
          autoconnect = true;
        };
        wifi = {
          mode = "infrastructure";
          ssid = "iotroam";
          # iotroam authenticates MAC + password: never use a randomized MAC.
          cloned-mac-address = "permanent";
        };
        wifi-security = {
          key-mgmt = "wpa-psk";
          psk = "$IOTROAM_PSK";
        };
        ipv4.method = "auto";
        ipv6 = {
          method = "auto";
          addr-gen-mode = "stable-privacy";
        };
      };
    };
  };
}
