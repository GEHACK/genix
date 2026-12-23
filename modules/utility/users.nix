{ admin_user, ... }: {
  users.users.root.openssh.authorizedKeys.keyFiles = [ ../../fanout_pubkey ];

  home-manager.users.${admin_user}.teammachine = {
    neovim.enable = true;
    firefox.enable = true;
  };
}
