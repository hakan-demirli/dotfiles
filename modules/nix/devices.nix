{ inputs, lib, ... }:
let
  devicesRoot = ../devices;

  deviceIds = lib.attrNames (
    lib.filterAttrs (
      name: type:
      type == "directory"
      && !lib.hasPrefix "_" name
      && builtins.pathExists (devicesRoot + "/${name}/default.nix")
    ) (builtins.readDir devicesRoot)
  );

  devicesFor =
    system:
    let
      pkgs = import inputs.nixpkgs {
        inherit system;
        config.allowUnfree = true;
      };
    in
    lib.genAttrs deviceIds (
      id:
      import (devicesRoot + "/${id}") {
        inherit pkgs system inputs;
        inherit (inputs) self;
      }
    );

  outputsOf =
    kind:
    lib.concatMapAttrs (
      id: device:
      lib.mapAttrs' (name: output: lib.nameValuePair "${id}-${name}" output) (device.${kind} or { })
    );
in
{
  perSystem =
    { pkgs, system, ... }:
    let
      devices = devicesFor system;
      packages = lib.filterAttrs (_: lib.meta.availableOn pkgs.stdenv.hostPlatform) (
        outputsOf "packages" devices
      );
    in
    {
      inherit packages;
      apps = outputsOf "apps" devices;
      legacyPackages = lib.optionalAttrs (system == "x86_64-linux") {
        externalBuilds = outputsOf "externalBuilds" devices;
        deviceBuilds = packages;
      };
    };

  flake.devices = lib.mapAttrs (_: device: {
    inherit (device) meta lib;
  }) (devicesFor "x86_64-linux");
}
