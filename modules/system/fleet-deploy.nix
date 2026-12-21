{
  cluster,
  inputs,
  lib,
  ...
}:
{
  cluster.autoUpgrade = {
    enable = true;
    planUrl = inputs.self.lib.deployPlanUrl cluster.deployController;
    flake = inputs.self.lib.forge.flake "dotfiles";
    onCalendar = lib.mkDefault "*:0/10";
    pushKeys = [
      "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIFqSvHkzRXUNI6SrV93YA4feHMuc2Xj1kkSvJTdH3gvH fleet-deploy-push"
    ];
  };
}
