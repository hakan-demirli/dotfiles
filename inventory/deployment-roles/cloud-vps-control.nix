{
  id = "cloud-vps-control";
  description = "Cloud VPS control plane";
  kind = "nixos";
  modules = [
    "infra:system/base"
    "infra:system/server-base"
    "infra:system/impermanence"
    "infra:system/ephemeral-root"
    "self:system/nix-settings"
    "infra:system/nix-builds"
    "self:services/journal-labels"
    "self:system/fleet-deploy"
    "self:system/fleet-member"
    "infra:services/headscale"
    "infra:services/tailscale"
    "infra:services/ntfy"
    "infra:services/reverse-ssh-server"
    "infra:services/slurm"
    "infra:services/slurm-metrics"
    "infra:services/buildbarn"
    "self:services/homepage"
    "infra:services/jellyfin"
    "self:services/transmission"
    "infra:services/fail2ban"
    "infra:services/forgejo"
    "infra:services/forgejo-merge-queue"
    "self:services/forgejo-repositories"
    "self:services/forge-ci"
    "infra:services/nix-farm"
    "self:services/nix-farm"
    "self:services/sops"
    "self:services/cliproxyapi"
    "self:services/tailnet-sites"
    "self:services/media-downloads"
    "self:deployment-roles/cloud-vps-control"
  ];
}
