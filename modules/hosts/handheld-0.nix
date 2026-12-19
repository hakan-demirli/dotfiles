{
  imports = [ ../services/wifi-profiles.nix ];

  services.wifiProfiles.enable = true;

  boot.growPartition = true;

  fileSystems."/".autoResize = true;
}
