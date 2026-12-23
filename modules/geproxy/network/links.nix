{ lib, config, ... }:
let
  inherit (config.geproxy) uplink networks;
  uplinks = [ uplink.interface ] ++ uplink.fallback;

  prefixLength = subnet: lib.toInt (lib.last (lib.splitString "/" subnet));
in
{
  networking = {
    useNetworkd = true;
    useDHCP = false;
    bridges = lib.mapAttrs' (
      _: net: lib.nameValuePair net.bridge { inherit (net) interfaces; }
    ) networks;
    interfaces =
      lib.mapAttrs' (
        _: net:
        lib.nameValuePair net.bridge {
          useDHCP = false;
          ipv4.addresses = [
            {
              inherit (net) address;
              prefixLength = prefixLength net.subnet;
            }
          ];
        }
      ) networks
      // lib.genAttrs uplinks (_: {
        useDHCP = true;
      });
  };

  systemd.network = {
    wait-online.anyInterface = true;
    networks = lib.mapAttrs' (
      _: net:
      lib.nameValuePair "40-${net.bridge}" {
        networkConfig = {
          ConfigureWithoutCarrier = true;
          MulticastDNS = net.mdns;
        };
        linkConfig.RequiredForOnline = "no";
      }
    ) networks
    // lib.listToAttrs (
      lib.imap0 (
        i: name:
        lib.nameValuePair "40-${name}" {
          networkConfig.MulticastDNS = true;
          # Beats networkd's per-type defaults (wifi 600, ethernet 1024); earlier in the list wins.
          dhcpV4Config.RouteMetric = 100 * (i + 1);
        }
      ) uplinks
    );
  };

  boot.kernel.sysctl = {
    "net.ipv4.ip_forward" = 1;
    "net.ipv6.conf.all.forwarding" = 1;
  };

  services.resolved = {
    enable = true;
    settings.Resolve = {
      MulticastDNS = "yes";
      LLMNR = false;
    };
  };
}
