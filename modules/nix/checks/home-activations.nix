{ inputs, lib, ... }:
{
  perSystem =
    { pkgs, system, ... }:
    let
      targets = (import ../../home/common/lib.nix).mkHomeTargets {
        inherit inputs;
        homeRoot = ../../home/users;
      };

      homeChecks = lib.listToAttrs (
        map (
          target:
          let
            id = lib.replaceStrings [ "@" ] [ "-" ] target.name;
          in
          {
            name = "home-${id}";
            value =
              pkgs.runCommand "check-home-${id}"
                {
                  target = inputs.self.homeConfigurations.${target.name}.activationPackage;
                }
                ''
                  test -e "$target"
                  touch "$out"
                '';
          }
        ) (lib.filter (target: target.system == system) targets)
      );
    in
    {
      checks = homeChecks;
    };
}
