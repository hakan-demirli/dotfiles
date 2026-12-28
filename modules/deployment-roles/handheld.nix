{
  lib,
  pkgs,
  owner,
  ...
}:
let
  eden = (pkgs.callPackage ../pkgs/eden-cross.nix { }).overrideAttrs (old: {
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

  # The console pairs devices from its shell, which registers no pairing
  # agent. Without an agent, the adapter is not bondable unless this option
  # is set, and a pairing does not store its keys.
  hardware.bluetooth.settings.General.AlwaysPairable = true;

  # No action of the console asks for a password, so its session has no
  # polkit agent.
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
