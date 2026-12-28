{ crossCompiled }:
final: prev:
let
  callPkgs = path: extra: final.callPackage path ({ pkgs = final; } // extra);
  cross = crossCompiled {
    inherit (final) lib;
    inherit prev;
    pkgs = final;
  };
in
{
  hyprlock = (cross.package "hyprlock").overrideAttrs (oldAttrs: {
    patches = (oldAttrs.patches or [ ]) ++ [
      # https://github.com/hyprwm/hyprlock/pull/1091
      ./patches/hyprlock-defer-auth-until-locked.patch
      # https://github.com/hyprwm/hyprlock/pull/1106
      ./patches/hyprlock-keep-pam-idle-for-fingerprint.patch
      # https://github.com/hyprwm/hyprlock/pull/1049
      ./patches/hyprlock-fingerprint-reclaim-after-sleep.patch
      # https://github.com/hyprwm/hyprlock/issues/1107
      ./patches/hyprlock-fingerprint-async-verify-stop.patch
      # https://github.com/hyprwm/hyprlock/issues/823
      ./patches/hyprlock-unlock-without-fade-out.patch
    ];
  });
  mangohud =
    ((cross.package "mangohud").override { inherit (final) linuxPackages; }).overrideAttrs
      (oldAttrs: {
        patches = (oldAttrs.patches or [ ]) ++ [
          # The GPU of a Qualcomm SoC on the mainline msm driver shows its load.
          ./patches/mangohud-msm-dpu-fdinfo.patch
          # A battery with a name without BAT, such as qcom-battmgr-bat, shows its power.
          ./patches/mangohud-find-batteries-by-type.patch
        ];
      });
  # https://github.com/NixOS/nixpkgs/pull/608027
  better-adb-sync = prev.better-adb-sync.overridePythonAttrs { pname = "betteradbsync"; };
  # https://github.com/NixOS/nixpkgs/pull/607248
  npm-lockfile-fix = prev.npm-lockfile-fix.overridePythonAttrs (oldAttrs: {
    postPatch = ''
      substituteInPlace setup.py \
        --replace-fail 'version="0.1.0"' 'version="${oldAttrs.version}"'
    '';
  });
  # opencode = prev.opencode.overrideAttrs (
  #   finalAttrs: oldAttrs: {
  #     version = "43b51f09-cache-fixes";
  #     src = prev.fetchFromGitHub {
  #       owner = "anomalyco";
  #       repo = "opencode";
  #       rev = "2662a4f955e563fd22cd5c4873ca350d21745275";
  #       hash = "sha256-qVkOgLXUU/vaWDZIkBeR3Fhkcz7cPshpyQIkuxwKUEM=";
  #     };
  #     patches = (oldAttrs.patches or [ ]) ++ [
  #       ./patches/opencode-cache-fixes.patch
  #       ./patches/opencode-continue-dummy-toast.patch
  #       ./patches/opencode-attach-event-scope.patch
  #     ];
  #     node_modules =
  #       if oldAttrs ? node_modules then
  #         oldAttrs.node_modules.overrideAttrs (_: {
  #           version = "43b51f09-cache-fixes";
  #           inherit (finalAttrs) src;
  #           buildPhase = ''
  #             runHook preBuild
  #
  #             bun install \
  #               --cpu="*" \
  #               --filter ./packages/app \
  #               --filter ./packages/desktop \
  #               --filter ./packages/opencode \
  #               --filter ./packages/ui \
  #               --ignore-scripts \
  #               --no-progress \
  #               --os="*"
  #
  #             bun --bun ./nix/scripts/canonicalize-node-modules.ts
  #             bun --bun ./nix/scripts/normalize-bun-binaries.ts
  #
  #             runHook postBuild
  #           '';
  #           outputHash = "sha256-w8yHW5UebW6O5I1zVTdMTmcMJ7MkdLILhwWyMYoHlMg=";
  #         })
  #       else
  #         (oldAttrs.node_modules or null);
  #
  #     postInstall = (oldAttrs.postInstall or "") + ''
  #       wrapProgram $out/bin/opencode \
  #         --set OPENCODE_CACHE_AUDIT 1 \
  #         --set OPENCODE_EXPERIMENTAL_CACHE_STABILIZATION 1 \
  #         --set OPENCODE_EXPERIMENTAL_CACHE_1H_TTL 0
  #     '';
  #   }
  # );

  libqalculate-fzf = callPkgs ./libqalculate-fzf.nix { };
  oskd = callPkgs ./oskd.nix { };
  ttf-wps-fonts = callPkgs ./ttf-wps-fonts.nix { };
}
// prev.lib.optionalAttrs prev.stdenv.hostPlatform.isAarch64 {
  # The V4L2 decoders of ARM SoCs return DRM PRIME frames with this patch, so
  # Moonlight renders them without copying each frame through the CPU. The hook
  # of qmake permits one Qt only, so Moonlight itself has no cross compiler.
  moonlight-qt =
    (prev.moonlight-qt.override {
      ffmpeg =
        ((cross.package "ffmpeg").override {
          # nixpkgs leaves these out of a cross build.
          withAss = true;
          withNvcodec = true;
          withVpx = true;
        }).overrideAttrs
          (oldAttrs: {
            patches = (oldAttrs.patches or [ ]) ++ [
              # https://github.com/LibreELEC/LibreELEC.tv/tree/master/packages/multimedia/ffmpeg/patches/v4l2-drmprime
              (final.fetchurl {
                url = "https://raw.githubusercontent.com/LibreELEC/LibreELEC.tv/cd0c6aab93d91cfd1a6043753c80616f551f5218/packages/multimedia/ffmpeg/patches/v4l2-drmprime/0001-v4l2-drmprime.patch";
                hash = "sha256-NAbLTsoaovRNYhAqmaOT4TVFvZKmS9lam00g+67at64=";
              })
            ];
            # FATE expects decoders without a pixel format list, and the patch declares one.
            doCheck = false;
          });
    }).overrideAttrs
      (oldAttrs: {
        # A program that pairs with a PIN gets the result as the exit status.
        patches = (oldAttrs.patches or [ ]) ++ [ ./patches/moonlight-pair-ends-without-a-dialog.patch ];
      });
}
