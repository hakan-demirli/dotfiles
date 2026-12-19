{ inputs, ... }:
{
  flake.homeConfigurations = (import ../home/common/lib.nix).mkHomeConfigurations {
    inherit inputs;
    homeRoot = ../home/users;
  };
}
