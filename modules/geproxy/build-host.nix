{ admin_user, ... }:
let
  inherit ((import ../../flake.nix).nixConfig) extra-substituters extra-trusted-public-keys;
in
{
  nix.settings = {
    trusted-users = [ admin_user ];
    substituters = extra-substituters;
    trusted-public-keys = extra-trusted-public-keys;
  };
}
