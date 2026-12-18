{
  lib,
  pkgs,
  host,
  cluster,
  ...
}:
let
  ownerUsername = cluster.users.${host.ownership.owner}.system_account.username;

  retroarch = pkgs.retroarch.withCores (
    cores: with cores; [
      beetle-pce-fast
      dolphin
      fbneo
      flycast
      gambatte
      genesis-plus-gx
      mgba
      mupen64plus
      nestopia
      pcsx-rearmed
      picodrive
      ppsspp
      snes9x
    ]
  );
in
{
  services = {
    sops.bootstrap.passwordAccount = "owner";

    openssh.settings.PermitRootLogin = lib.mkForce "no";

    speechd.enable = false;

    tailscale.loginServerHost = "sshr.polarbearvuzi.com";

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

  users.users.${ownerUsername}.extraGroups = [
    "input"
    "uinput"
    "video"
  ];

  environment.systemPackages = [
    retroarch
    pkgs.azahar
    pkgs.dolphin-emu
    pkgs.flycast
    pkgs.lgogdownloader
    pkgs.melonds
    pkgs.ppsspp
  ];
}
