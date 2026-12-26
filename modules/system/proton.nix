{ pkgs, ... }:
let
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
  environment = {
    systemPackages = [ (pkgs.callPackage ../pkgs/umu-launcher.nix { inherit umu-launcher; }) ];
    sessionVariables = {
      PROTONPATH = "${pkgs.proton-ge-bin.steamcompattool}";
      # Wine's Wayland driver. Through XWayland, a game sees the native modes of a
      # rotated panel (the portrait 1080x1920 of the handheld) and picks a wrong size.
      PROTON_ENABLE_WAYLAND = "1";
    };
  };
}
