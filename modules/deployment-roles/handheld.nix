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

  # nixpkgs builds the Steam runtime environment for x86 multilib only.
  steamRuntime = pkgs.steam.override {
    buildFHSEnv =
      args:
      pkgs.buildFHSEnv (
        args
        // {
          multiArch = false;
          targetPkgs = fhsPkgs: args.targetPkgs (fhsPkgs // { glibc_multi = fhsPkgs.glibc; });
        }
      );
  };

  umuPatch =
    rev: hash:
    pkgs.fetchpatch {
      url = "https://github.com/Open-Wine-Components/umu-launcher/commit/${rev}.patch";
      inherit hash;
    };

  umu-launcher =
    if pkgs.stdenv.hostPlatform.isx86 then
      pkgs.umu-launcher
    else
      pkgs.umu-launcher.override {
        steam = steamRuntime;
        umu-launcher-unwrapped = pkgs.umu-launcher-unwrapped.overridePythonAttrs (old: {
          patches = (old.patches or [ ]) ++ [
            # https://github.com/Open-Wine-Components/umu-launcher/pull/712
            (umuPatch "d0fe3b239e7027989a724209fe94bd261f8e8617" "sha256-RmzWkWqhpDjEWDm3/4mu7Jw5Htrd+XcvVlG+wAsi3Ko=")
            # https://github.com/Open-Wine-Components/umu-launcher/pull/748
            (umuPatch "7651cc82f222f8e53f72c26dfa1e70b8b6f108d4" "sha256-LuEZdcjefQacoqznwjOiBiwTYN9ECve7VjIPFYxwBA8=")
            (umuPatch "be94f8b05590ed75702e4dead1b790fb11483366" "sha256-Q54a2JvjjmRoKCcVmgvvuKMcbmCoa4tWTC3TBy5URT0=")
            (umuPatch "dd7153583046c7c36e863a9fbcc3e28c056edeab" "sha256-QGLN/IXRJ8WUNhFL6G699AnzUCMKx8RFX3uD5rzD9xE=")
          ];
        });
      };
in
{
  services = {
    sops.bootstrap.passwordAccount = "owner";

    speechd.enable = false;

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

  environment = {
    systemPackages = [
      armsx2
      umu-launcher
      pkgs.eden
      pkgs.lgogdownloader
      pkgs.vita3k
    ];

    sessionVariables.PROTONPATH = "${pkgs.proton-ge-bin.steamcompattool}";
  };
}
