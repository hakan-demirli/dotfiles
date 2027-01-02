{
  cluster,
  inputs,
  ...
}:
{
  imports = [ ./fleet-home-upgrade.nix ];

  cluster.autoUpgrade = {
    enable = true;
    planUrl = inputs.self.lib.deployPlan.url cluster.deployController;
    flake = inputs.self.lib.forge.flake "dotfiles";
    onCalendar = "*-*-* 02..04:30:00 Europe/Zurich";
    pushKeys = [
      "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIFqSvHkzRXUNI6SrV93YA4feHMuc2Xj1kkSvJTdH3gvH fleet-deploy-push"
    ];
  };
}
