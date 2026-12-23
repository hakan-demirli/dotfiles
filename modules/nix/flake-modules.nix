{ inputs, ... }:
{
  imports = [
    inputs.infra-lib.flakeModules.dendritic-tools
    inputs.infra-lib.flakeModules.devshells
    inputs.infra-lib.flakeModules.formatter
    inputs.infra-lib.flakeModules.lint
  ];

  lint = {
    root = ../..;
    ciScope = "portable";
  };
}
