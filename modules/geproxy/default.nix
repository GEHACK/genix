{
  lib,
  pkgs,
  config,
  loom_url,
  ...
}:
let
  operatorKeys = lib.pipe ../../authorized_keys [
    builtins.readFile
    (lib.splitString "\n")
    (map lib.strings.trim)
    (lib.filter (l: l != "" && !(lib.hasPrefix "#" l)))
  ];
in
{
  imports = [
    ../grub-efi.nix
    ./backups.nix
    ./balloons.nix
    ./build-host.nix
    ./cache.nix
    ./cds.nix
    ./cuproxy.nix
    ./ddns.nix
    ./devdocs.nix
    ./fanout.nix
    ./imaged.nix
    ./iso-publish.nix
    ./judge.nix
    ./loom.nix
    ./monitoring.nix
    ./network
    ./ntp.nix
    ./stoelendans.nix
    ./tunnel.nix
  ];

  environment.systemPackages = [ pkgs.waypipe ];

  sops.secrets.fanout-ssh-key = {
    owner = "deploy";
    group = "deploy";
    mode = "0400";
  };

  services.buildFanout = {
    enable = true;
    inventoryUrl = "${loom_url}/api/inventory";
    sshKeyFile = config.sops.secrets.fanout-ssh-key.path;
    authorizedKeys = operatorKeys;
    sshOpts = [
      "-o"
      "UserKnownHostsFile=/dev/null"
      "-o"
      "GlobalKnownHostsFile=/dev/null"
      "-o"
      "StrictHostKeyChecking=no"
    ];
  };
}
