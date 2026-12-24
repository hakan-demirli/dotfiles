{ owner, ... }:
{
  services = {
    sops.bootstrap.passwordAccount = "root";

    slurm-cluster.enable = true;
  };

  programs.nix-ld.enable = true;

  users.users.${owner.username}.linger = true;

  boot.binfmt.emulatedSystems = [
    "aarch64-linux"
    "riscv64-linux"
  ];

}
