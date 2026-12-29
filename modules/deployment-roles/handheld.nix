{
  inputs,
  lib,
  pkgs,
  owner,
  ...
}:
let
  eden =
    (pkgs.callPackage ../pkgs/eden-cross.nix {
      crossCompiled = inputs.infra-lib.lib.crossCompiled { inherit lib pkgs; };
    }).overrideAttrs
      (old: {
        patches = (old.patches or [ ]) ++ [ ./eden-fibers-read-the-data-of-their-host-thread.patch ];
      });

  emulator = platform: package: pkgs.callPackage ../pkgs/emulator.nix { inherit package platform; };
in
{
  services = {
    displayManager = {
      defaultSession = "hyprland";
      autoLogin = {
        enable = true;
        user = owner.username;
      };
    };

    logind.settings.Login = {
      HandlePowerKey = "suspend";
      HandlePowerKeyLongPress = "poweroff";
    };

    vector.settings.sinks.victorialogs.batch = {
      max_events = lib.mkForce 10000;
      timeout_secs = lib.mkForce 3600;
    };
  };

  # The shell of the desktop is the agent for polkit and for the pairings.
  services.blueman.enable = lib.mkForce false;
  # It mounts the disks too.
  services.devmon.enable = lib.mkForce false;
  systemd.user.services.polkit-gnome-authentication-agent-1.enable = false;

  users.users.${owner.username}.extraGroups = [ "video" ];

  environment.systemPackages = [
    (emulator "ps2" (pkgs.callPackage ../pkgs/armsx2.nix { }))
    (emulator "switch" eden)
    pkgs.extremetuxracer
    pkgs.lgogdownloader
    pkgs.vita3k
  ];
}
