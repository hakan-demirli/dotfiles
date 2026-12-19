{
  services.sops.bootstrap.passwordAccount = "owner";

  networking.networkmanager.enable = true;
  programs.nix-ld.enable = true;

  security.sudo.wheelNeedsPassword = true;
}
