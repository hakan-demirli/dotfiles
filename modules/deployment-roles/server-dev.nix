{ owner, ... }:
{
  services = {
    sops.bootstrap.passwordAccount = "root";

    slurm-cluster.enable = true;
  };

  networking.networkmanager.enable = true;
  programs.nix-ld.enable = true;

  security.sudo = {
    wheelNeedsPassword = true;
    extraConfig = ''
      Defaults:%wheel rootpw
    '';
  };

  users.users.${owner.username}.linger = true;

  boot.binfmt.emulatedSystems = [
    "aarch64-linux"
    "riscv64-linux"
  ];

}
