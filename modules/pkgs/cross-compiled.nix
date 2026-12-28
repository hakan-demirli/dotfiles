# A package for the host of pkgs, from a compiler that runs on x86_64. The farm
# emulates aarch64, and there the compiler of the host takes hours. The
# libraries stay the ones of the host, because the binary caches have them.
{
  lib,
  pkgs,
  # An overlay that replaces the package gives the set without the overlay.
  prev ? pkgs,
}:
let
  inherit (pkgs.stdenv) hostPlatform;

  cross = import pkgs.path {
    localSystem = "x86_64-linux";
    crossSystem = hostPlatform.system;
    inherit (pkgs) config;
  };

  # mkDerivation takes the tool of the builder or the library of the host from
  # one argument, by the list of dependencies that has it.
  spliced = cross.splicePackages {
    inherit (cross) pkgsBuildBuild pkgsBuildHost pkgsBuildTarget;
    pkgsHostHost = pkgs;
    pkgsHostTarget = pkgs;
    pkgsTargetTarget = pkgs;
  };

  # A standard environment is a derivation too, but it has the compiler. An
  # argument that does not exist on the host throws. A package set, such as
  # kdePackages, stays the one of cross, so the caller overrides it if the
  # package takes a library from it.
  isLibrary =
    argument: (builtins.tryEval (lib.isDerivation argument && !(argument ? mkDerivation))).value;

  compile =
    name:
    let
      libraries = lib.filterAttrs (_: isLibrary) (
        lib.intersectAttrs (lib.functionArgs cross.${name}.override) spliced
      );
    in
    (cross.${name}.override libraries).overrideAttrs (old: {
      # CMake asks the pkg-config of the host for the directory of wayland.xml.
      buildInputs =
        old.buildInputs or [ ] ++ lib.optional (libraries ? wayland-scanner) pkgs.wayland-scanner;
    });
in
{
  inherit (cross) buildPackages;

  package = name: if hostPlatform.isAarch64 then compile name else prev.${name};
}
