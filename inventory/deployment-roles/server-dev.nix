{
  id = "server-dev";
  description = "Individually-used workstation acting as a slurm compute node and submit host";
  kind = "nixos";
  modules = [
    "infra:system/base"
    "infra:system/server-base"
    "self:system/nix-settings"
    "infra:system/nix-builds"
    "self:services/journal-labels"
    "self:system/fleet-deploy"
    "self:system/fleet-member"
    "infra:system/impermanence"
    "infra:system/ephemeral-root"
    "infra:system/virtualisation"
    "infra:services/tailscale"
    "infra:services/apptainer"
    "infra:services/bees"
    "infra:services/slurm"
    "infra:services/buildbarn"
    "self:services/transmission"
    "self:services/sops"
    "infra:services/nix-farm"
    "self:services/nix-farm"
    "self:deployment-roles/server-dev"
  ];
}
