{ inputs, ... }:
{
  imports = [ ../services/wifi-profiles.nix ];

  services.wifiProfiles = {
    enable = true;
    sopsFile = inputs.self + /secrets/wifi/networks.yaml;
    keyFile = "/home/emre/.config/sops/age/wifi.key";
  };

  boot.growPartition = true;

  fileSystems."/".autoResize = true;
}
