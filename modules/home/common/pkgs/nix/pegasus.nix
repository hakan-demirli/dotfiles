{
  config,
  lib,
  pkgs,
  ...
}:
let
  metafile = import ./pegasus-metafile.nix {
    inherit lib;
    inherit (pkgs) bash;
  };
in
{
  home.packages = [ pkgs.pegasus-frontend ];

  xdg.configFile."pegasus-frontend/metafiles/games.metadata.pegasus.txt".text =
    metafile "${config.home.homeDirectory}/Desktop/Games";
}
