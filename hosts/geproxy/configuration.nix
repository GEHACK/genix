{
  config,
  geproxy_ip,
  contest_subnet,
  admin_ip,
  admin_subnet,
  admin_user,
  ...
}:
let
  everywhere = {
    contest = [ 443 ];
    admin = [ 443 ];
    uplink = [ 443 ];
  };
in
{
  imports = [
    ./disko.nix
    ../../modules
    ../../modules/geproxy
  ];

  geproxy = {
    uplink = {
      interface = "eno1";
      fallback = [ "wlp6s0" ];
      allow = [ "ssh" ];
    };

    networks = {
      contest = {
        interfaces = [
          "eno3"
          "eno4"
          "eno5"
          "eno6"
        ];
        address = geproxy_ip;
        subnet = contest_subnet;
        internet = "switchable";
        allow = [
          "ntp"
          "printing"
          "imaged"
          "cache"
        ];
        # The CDS is found as cds.local on the admin network, so names from this one are not used.
        mdns = false;
        pxe.enable = true;
        domain = "contest.local";
        dhcp = {
          range = [
            "10.0.0.50"
            "10.0.0.250"
          ];
          reservations = {
            printer = {
              mac = "b0:0c:d1:de:f0:0d";
              ip = "10.0.0.10";
            };
            escpos = {
              mac = "02:20:d7:6f:20:cc";
              ip = "10.0.0.11";
            };
          };
        };
      };

      admin = {
        interfaces = [ "eno2" ];
        address = admin_ip;
        subnet = admin_subnet;
        internet = "always";
        reach = [ "contest" ];
        allow = [
          "ssh"
          "ntp"
          "cache"
          "printing"
        ];
        dhcp.range = [
          "10.0.1.50"
          "10.0.1.250"
        ];
      };
    };

    proxy = {
      authentik = "https://authentik.gewis.nl";
      sites = {
        judge.expose = everywhere;
        loom = {
          expose = {
            contest = [ 443 ];
            admin = [ 443 ];
          };
          tunnel = 443;
        };
        docs.expose = everywhere;
        metrics.expose = {
          contest = [ 443 ];
          admin = [ 443 ];
        };
        grafana = {
          expose.admin = [ 443 ];
          tunnel = 443;
        };
        balloons.expose.admin = [ 443 ];
        stoelendans.expose.admin = [ 443 ];
        cds = {
          expose = everywhere // {
            contest = [
              443
              8443
            ];
            admin = [
              443
              8443
            ];
          };
          tunnel = 443;
        };
        imaged = {
          expose.admin = [ 443 ];
          tunnel = 443;
        };
      };
    };

    backups.enable = true;
    tunnel.enable = true;

    loomDns.enable = true;
    loom.enable = true;
    monitoring.enable = true;
    ntp.enable = true;
    ddns.enable = true;
    cuproxy.enable = true;
    imaged.enable = true;
    balloons.enable = true;
    stoelendans.enable = true;
    devdocs.enable = true;
    cds.enable = true;
    cache.enable = true;
    isoPublish.enable = true;
  };

  sops.secrets."iotroam.geproxy-psk" = { };
  sops.templates."wireless.conf" = {
    content = "iotroam=${config.sops.placeholder."iotroam.geproxy-psk"}\n";
    owner = "wpa_supplicant";
    restartUnits = [ "wpa_supplicant.service" ];
  };

  networking = {
    hostName = "geproxy";
    wireless = {
      enable = true;
      secretsFile = config.sops.templates."wireless.conf".path;
      networks."iotroam".pskRaw = "ext:iotroam";
    };
  };

  home-manager.users.${admin_user}.teammachine.neovim.enable = true;

  hardware.enableRedistributableFirmware = true;

  hardware.bluetooth.enable = false;

  time.timeZone = "Europe/Amsterdam";
  i18n.defaultLocale = "en_US.UTF-8";

  system.stateVersion = "25.11";
}
