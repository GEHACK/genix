let
  mountOptions = [
    "compress=zstd"
    "noatime"
  ];
in
{
  disko.devices = {
    disk = {
      my-disk = {
        device = "/dev/nvme0n1";
        type = "disk";
        content = {
          type = "gpt";
          partitions = {
            ESP = {
              type = "EF00";
              size = "500M";
              content = {
                type = "filesystem";
                format = "vfat";
                mountpoint = "/boot";
                mountOptions = [ "umask=0077" ];
              };
            };
            root = {
              size = "100%";
              content = {
                type = "btrfs";
                mountpoint = "/btrfs";
                inherit mountOptions;
                subvolumes = {
                  root = {
                    mountpoint = "/";
                    inherit mountOptions;
                  };
                  team = {
                    mountpoint = "/home/team";
                    inherit mountOptions;
                  };
                  nix = {
                    mountpoint = "/nix";
                    inherit mountOptions;
                  };
                  snapshots = { };
                };
              };
            };
          };
        };
      };
    };
  };
}
