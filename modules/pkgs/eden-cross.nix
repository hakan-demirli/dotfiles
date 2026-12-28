{ lib, pkgs }:
let
  crossCompiled = pkgs.callPackage ./cross-compiled.nix { };
  inherit (crossCompiled) buildPackages;
in
((crossCompiled.package "eden").override {
  inherit (pkgs) kdePackages;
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
}).overrideAttrs
  (old: {
    cmakeFlags = old.cmakeFlags ++ [
      (lib.cmakeFeature "QT_HOST_PATH" "${buildPackages.qt6.qtbase}")
      (lib.cmakeFeature "QT_ADDITIONAL_HOST_PACKAGES_PREFIX_PATH" "${buildPackages.qt6.qttools}")
    ];
  })
