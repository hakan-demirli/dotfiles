{
  lib,
  pkgs,
  host,
  cluster,
  ...
}:
let
  ownerUsername = cluster.users.${host.ownership.owner}.system_account.username;

  armsx2 = pkgs.appimageTools.wrapType2 rec {
    pname = "armsx2";
    version = "3.0.4";
    src = pkgs.fetchurl {
      url = "https://github.com/ARMSX2/ARMSX2/releases/download/${version}/ARMSX2-${version}-Linux-arm64.AppImage";
      hash = "sha256-fbw5j9DYMGmjguVVM47QMDeMHSjmUnMots1ccNnaPfU=";
    };
    meta = {
      description = "PlayStation 2 emulator for ARM64, based on PCSX2";
      homepage = "https://github.com/ARMSX2/ARMSX2";
      license = lib.licenses.gpl3Plus;
      mainProgram = "armsx2";
      platforms = [ "aarch64-linux" ];
    };
  };

  # The farm builds Eden with an emulated CPU. The link with link-time
  # optimisation takes more than 8 GiB of memory there. Without it, GCC
  # warns about values that can be uninitialized, and Eden makes these
  # warnings errors.
  eden = pkgs.eden.overrideAttrs (old: {
    patches = (old.patches or [ ]) ++ [ ./eden-fibers-read-the-data-of-their-host-thread.patch ];
    cmakeFlags = lib.remove (lib.cmakeBool "ENABLE_LTO" true) old.cmakeFlags ++ [
      (lib.cmakeBool "ENABLE_LTO" false)
    ];
    env = old.env or { } // {
      NIX_CFLAGS_COMPILE = "-Wno-error=maybe-uninitialized";
    };
  });

in
{
  services = {
    displayManager = {
      defaultSession = "hyprland";
      autoLogin = {
        enable = true;
        user = ownerUsername;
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

  users.users.${ownerUsername}.extraGroups = [ "video" ];

  environment.systemPackages = [
    armsx2
    eden
    pkgs.extremetuxracer
    pkgs.lgogdownloader
    pkgs.vita3k
  ];
}
