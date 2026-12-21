{ inputs, lib, ... }:
let
  portableSystem = "x86_64-linux";

  trait =
    output: attribute: allowed: default: system: name:
    let
      value = inputs.self.${output}.${system}.${name}.${attribute} or default;
    in
    if lib.elem value allowed then
      value
    else
      throw "${output}.${system}.${name}.${attribute} is ${builtins.toJSON value}, expected one of: ${lib.concatStringsSep ", " allowed}";

  scopeOf = trait "checks" "ciScope" [
    "native"
    "portable"
  ] "native";

  # A large package that changes with every commit declares the evaluation scope:
  # CI instantiates it and does not build it. A package with the same output on
  # every system, as generated text, declares the portable scope.
  packageScopeOf = trait "packages" "ciScope" [
    "native"
    "portable"
    "evaluation"
  ] "native";

  checks = lib.mapAttrs (
    system: lib.filterAttrs (name: _: scopeOf system name == "native" || system == portableSystem)
  ) inputs.self.checks;

  inherit (inputs.self.lib) inventory;
  ciHost = lib.head inventory.services.nixbot.hosts;
  archOf = id: inventory.hosts.${id}.hardware.arch;
  ciSystems = lib.unique (map archOf ([ ciHost ] ++ inventory.hostsByDeploymentRole.server-dev));
  ciPkgs = inputs.nixpkgs.legacyPackages.${archOf ciHost};
  inherit (inputs.self.lib.forge.identities) bot;

  devices = lib.genAttrs (lib.intersectLists ciSystems (lib.attrNames inputs.self.legacyPackages)) (
    system:
    let
      packages = inputs.self.legacyPackages.${system};
    in
    packages.deviceBuilds or { } // packages.externalBuilds or { }
  );

  instantiated =
    system: name: package:
    inputs.nixpkgs.legacyPackages.${system}.runCommand "instantiate-${name}" {
      derivation = builtins.unsafeDiscardStringContext package.drvPath;
    } ''echo "$derivation" > "$out"'';

  deviceJobNames = lib.concatMap lib.attrNames (lib.attrValues devices);

  packages = lib.genAttrs ciSystems (
    system:
    lib.mapAttrs
      (
        name: package:
        if packageScopeOf system name == "evaluation" then instantiated system name package else package
      )
      (
        lib.filterAttrs (name: _: packageScopeOf system name != "portable" || system == portableSystem) (
          removeAttrs inputs.self.packages.${system} deviceJobNames
        )
      )
  );
in
{
  flake = {
    hydraJobs = {
      checks = lib.genAttrs ciSystems (system: checks.${system} or { });
      inherit devices packages;
    };

    herculesCI =
      { primaryRepo, ... }:
      inputs.infra-lib.lib.mkForgeFlow {
        pkgs = ciPkgs;
        inherit primaryRepo bot;
        update = {
          hour = 7;
          minute = 17;
          merge = "manual";
        };
      };
  };
}
