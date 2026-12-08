pkgs:
let
  ideavim = pkgs.fetchzip {
    pname = "ideavim";
    version = "2.49.1";
    url = "https://plugins.jetbrains.com/files/164/1225302/IdeaVIM-2.49.1.zip";
    hash = "sha256-sPxVFZ19Ckjyv5jgFicOn+P8o9OT7F4dbGkzSRkv3Ig=";
  };
  withIdeaVim = ide: pkgs.jetbrains.plugins.addPlugins ide [ ideavim ];
in
{
  idea = withIdeaVim pkgs.intellij-idea;
  clion = withIdeaVim pkgs.clion;
  pycharm = withIdeaVim pkgs.pycharm;
}
