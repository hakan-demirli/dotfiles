{ pkgs, ... }:
let
  crossCompiled = pkgs.callPackage ../pkgs/cross-compiled.nix { };
in
{
  programs.hyprland.package = (crossCompiled.package "hyprland").overrideAttrs (old: {
    patches = (old.patches or [ ]) ++ [
      ./hyprland-touch-ignores-pointer-constraints.patch
      ./hyprland-dpms-wake-consumes-input.patch
    ];
  });
}
