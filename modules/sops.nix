{ lib, ... }: {
  sops = {
    age.keyFile = "/etc/sops/hostkey";
    defaultSopsFile = lib.mkDefault ../secrets.yaml;
    defaultSopsFormat = "yaml";
  };
}
