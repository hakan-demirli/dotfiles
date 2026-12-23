{
  config,
  lib,
  pkgs,
  cluster,
  inputs,
  ...
}:
let
  metricsHost = lib.head cluster.hostsByDeploymentRole.mgmt-observability;
  inherit (inputs.self.lib) forge;
  buildableSystems = [
    pkgs.stdenv.hostPlatform.system
  ]
  ++ config.boot.binfmt.emulatedSystems;
  unbuildableHosts = lib.attrNames (
    lib.filterAttrs (
      _: host: host.cache && !lib.elem host.system buildableSystems
    ) inputs.self.lib.intent.deployPlan.hosts
  );
in
{
  assertions = [
    {
      assertion = unbuildableHosts == [ ];
      message = "the fleet deploy controller builds and caches ${lib.concatStringsSep ", " unbuildableHosts}, but cannot build their systems; add them to boot.binfmt.emulatedSystems";
    }
  ];

  sops.secrets."fleet-deploy/push-ssh-key".owner = "fleet-deploy";

  services = {
    fleet-deploy-controller = {
      repository = forge.repository "dotfiles";
      branch = "main";
      flake = forge.flake "dotfiles";
      metricsUrl = "http://${inputs.self.lib.tailnet.fqdn metricsHost}:${toString inputs.infra-lib.lib.ports.metricsQuery}";
      push.sshKeyFile = config.sops.secrets."fleet-deploy/push-ssh-key".path;
    };

    cluster-harmonia = {
      firewallInterface = config.services.tailscale.interfaceName;
      signKey = {
        source = "sops";
        sopsKeyName = "fleet-deploy-cache-key";
      };
    };
  };
}
