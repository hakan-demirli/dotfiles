{
  imports = [ ../services/wifi-profiles.nix ];

  time.timeZone = "Europe/Istanbul";

  services.wifiProfiles.enable = true;

  boot.growPartition = true;

  fileSystems."/".autoResize = true;
}
