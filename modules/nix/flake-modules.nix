{ inputs, ... }:
{
  imports = [
    inputs.infra-lib.flakeModules.dendritic-tools
  ];
}
