{
  id = "server-dev";
  description = "Individually-used workstation acting as a slurm compute node and submit host";
  kind = "nixos";
  modules = [
    "infra:system/base"
    "infra:system/server-base"
    "self:system/nix-settings"
    "self:services/journal-labels"
    "self:system/fleet-deploy"
    "infra:system/impermanence"
    "infra:system/ephemeral-root"
    "infra:system/virtualisation"
    "infra:services/tailscale"
    "infra:services/apptainer"
    "infra:services/bees"
    "infra:services/slurm"
    "infra:services/buildbarn"
    "self:services/buildbarn-toolchains"
    "self:services/sops"
    "self:services/nix-build-farm"
    "self:deployment-roles/server-dev"
  ];
}
