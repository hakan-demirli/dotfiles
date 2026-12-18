{
  lib,
  pkgs,
  host,
  cluster,
  ...
}:
let
  ownerUsername = cluster.users.${host.ownership.owner}.system_account.username;
in
{
  services = {
    sops.bootstrap.passwordAccount = "owner";

    openssh.settings.PermitRootLogin = lib.mkForce "no";

    speechd.enable = false;

    pipewire.wireplumber.extraConfig."10-bluetooth-policy" = {
      "wireplumber.settings" = {
        "bluetooth.autoswitch-to-headset-profile" = false;
      };

      "monitor.bluez.properties" = {
        "bluez5.roles" = [
          "a2dp_sink"
          "a2dp_source"
        ];
      };

      "monitor.bluez.rules" = [
        {
          matches = [
            { "device.name" = "~bluez_card.*"; }
          ];
          actions.update-props = {
            "bluez5.auto-connect" = [ "a2dp_sink" ];
          };
        }
      ];
    };

    tailscale.loginServerHost = "sshr.polarbearvuzi.com";

    yubikey.pamOrigin = "pam://emre-sudo";

    displayManager.sddm.theme = "sddm-astronaut-theme";
  };

  users.users.${ownerUsername} = {
    linger = true;
    extraGroups = [
      "input"
      "uinput"
    ];
  };

  environment.systemPackages = [
    (pkgs.callPackage ../pkgs/sddm-astronaut.nix { })
    pkgs.gparted
  ];

  fonts.packages = [
    (pkgs.callPackage ../pkgs/ms-fonts.nix { })
  ];
}
