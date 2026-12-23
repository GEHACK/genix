{ pkgs, config, admin_user, ... }:
{

  sops.secrets.hashed-password.neededForUsers = true;

  security.sudo.wheelNeedsPassword = false;
  users = {
    mutableUsers = false;
    users = {
      root.openssh.authorizedKeys.keyFiles = [ ../authorized_keys ];
      ${admin_user} = {
        isNormalUser = true;
        extraGroups = [
          "wheel"
          "docker"
        ];
        hashedPasswordFile = config.sops.secrets.hashed-password.path;
        openssh.authorizedKeys.keyFiles = [ ../authorized_keys ];
        shell = pkgs.zsh;
      };
    };
  };

  programs.zsh.enable = true;
}
