{
  inputs,
  lib,
  pkgs,
  ...
}:
let
  crossCompiled = inputs.infra-lib.lib.crossCompiled { inherit lib pkgs; };
in
{
  programs.hyprland.package = (crossCompiled.package "hyprland").overrideAttrs (old: {
    patches = (old.patches or [ ]) ++ [
      ./hyprland-touch-ignores-pointer-constraints.patch
      ./hyprland-dpms-wake-consumes-input.patch
    ];
  });
}
