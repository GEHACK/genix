{ lib, config, ... }:
{
  options.geproxy.devdocs.enable = lib.mkEnableOption "DevDocs as proxy site `docs`";

  config = lib.mkIf config.geproxy.devdocs.enable {
    virtualisation.oci-containers = {
      backend = "docker";
      containers.devdocs = {
        # Pinned: once on disk it starts without internet, and never changes mid-contest.
        image = "ghcr.io/gehack/devdocs:latest-alpine@sha256:2ba7acf67ea2e50f9c9630fa4aa4b79cfe8c1522edf1b8734a1b09fccf33930e";
        autoStart = true;
        extraOptions = [ "--platform=linux/amd64" ];
        ports = [ "127.0.0.1:3002:9292" ];
        environment.PERMITTED_HOSTS = config.geproxy.proxy.sites.docs.host;
      };
    };

    geproxy.proxy.sites.docs.upstream = "http://127.0.0.1:3002";
  };
}
