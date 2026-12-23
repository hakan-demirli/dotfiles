{ inputs, ... }:
{
  imports = [
    inputs.infra-lib.flakeModules.dendritic-tools
    inputs.infra-lib.flakeModules.formatter
  ];
}
