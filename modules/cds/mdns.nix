_: {
  services.avahi = {
    enable = true;
    settings = {
      server.use-ipv6 = false;
      publish = {
        disable-publishing = false;
        publish-addresses = true;
      };
    };
  };
}
