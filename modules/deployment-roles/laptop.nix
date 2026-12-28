{
  lib,
  pkgs,
  owner,
  ...
}:
{
  services = {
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

    # The shell of the desktop is the agent for polkit and for the pairings.
    blueman.enable = lib.mkForce false;
    # It mounts the disks too.
    devmon.enable = lib.mkForce false;

    yubikey.pamOrigin = "pam://${owner.username}-sudo";

    displayManager.sddm.theme = "sddm-astronaut-theme";
  };

  systemd.user.services.polkit-gnome-authentication-agent-1.enable = false;

  users.users.${owner.username}.linger = true;

  environment.systemPackages = [
    (pkgs.callPackage ../pkgs/sddm-astronaut.nix { })
    pkgs.gparted
  ];

  fonts.packages = [
    (pkgs.callPackage ../pkgs/ms-fonts.nix { })
  ];

  networking.useDHCP = lib.mkDefault true;

  boot = {
    binfmt.emulatedSystems = [
      "aarch64-linux"
      "riscv64-linux"
    ];
    kernel.sysctl = {
      "net.ipv4.ip_forward" = 1;
      "fs.file-max" = "20480000";
      "fs.inotify.max_user_watches" = "20480000";
      "fs.inotify.max_user_instances" = "20480000";
      "fs.inotify.max_queued_events" = "20480000";
      "kernel.perf_event_paranoid" = 1;
    };
  };
}
