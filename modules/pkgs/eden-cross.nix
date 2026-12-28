# Eden for an aarch64 host, from a compiler that runs on x86_64. The farm
# emulates aarch64, and there the compiler of the host takes hours. The
# libraries stay the ones of the host, because the binary caches have them.
{ lib, pkgs }:
let
  cross = import pkgs.path {
    localSystem = "x86_64-linux";
    crossSystem = pkgs.stdenv.hostPlatform.system;
    inherit (pkgs) config;
  };
  inherit (cross) buildPackages;

  tools = [
    "callPackage"
    "cmake"
    "fetchFromGitHub"
    "fetchFromGitea"
    "fetchpatch"
    "fetchurl"
    "glslang"
    "lib"
    "ninja"
    "pkg-config"
    "python3"
    "stdenv"
    "wrapGAppsHook3"
    "writeScript"
  ];
  libraries = lib.getAttrs (lib.subtractLists tools (lib.attrNames (lib.functionArgs cross.eden.override))) pkgs;
in
(cross.eden.override (
  libraries
  // {
    qt6 = pkgs.qt6 // {
      # Its setup hook permits one Qt only, so CMake gets the x86_64 tools below.
      qttools = null;
      wrapQtAppsHook = buildPackages.qt6.wrapQtAppsHook.override {
        inherit (pkgs.qt6) qtbase qtwayland;
      };
    };
    wrapGAppsHook3 = buildPackages.wrapGAppsHook3.override {
      inherit (pkgs)
        dconf
        gobject-introspection
        gtk3
        librsvg
        ;
    };
  }
)).overrideAttrs
  (old: {
    cmakeFlags = old.cmakeFlags ++ [
      (lib.cmakeFeature "QT_HOST_PATH" "${buildPackages.qt6.qtbase}")
      (lib.cmakeFeature "QT_ADDITIONAL_HOST_PACKAGES_PREFIX_PATH" "${buildPackages.qt6.qttools}")
    ];
  })
