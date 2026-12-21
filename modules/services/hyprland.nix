{ pkgs, ... }:
{
  programs.hyprland.package = pkgs.hyprland.overrideAttrs (old: {
    patches = (old.patches or [ ]) ++ [ ./hyprland-touch-ignores-pointer-constraints.patch ];
  });
}
