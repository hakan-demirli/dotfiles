{
  lib,
  stdenv,
  buildPackages,
  fetchFromGitHub,
  rustPlatform,
  inputplumber,
  glib,
  libssc,
}:
let
  cross = !stdenv.buildPlatform.canExecute stdenv.hostPlatform;
  sscLibraryPath = lib.makeLibraryPath [
    glib
    libssc
  ];
  sscSonames = [
    "libglib-2.0.so.0"
    "libgio-2.0.so.0"
    "libgobject-2.0.so.0"
    "libssc.so.2"
  ];
in
inputplumber.overrideAttrs (
  finalAttrs: previous: {
    version = "0.86.0";

    src = fetchFromGitHub {
      owner = "ShadowBlip";
      repo = "InputPlumber";
      rev = "400d42c39fef529f5608fc16525f17314f74429d";
      hash = "sha256-nkcvqoexmw6ax3pLJJVDB0lhNbg9OVuqKahOJy0Y+PU=";
    };

    patches = (previous.patches or [ ]) ++ [
      ./patches/0001-feat-Hardware-Support-Qualcomm-SSC-sensors-through-F.patch
      ./patches/0002-feat-ssc-remove-the-gyro-bias-learned-while-the-devi.patch
      ./patches/0003-feat-Hardware-Support-enable-SSC-gyro-and-accel.patch
      ./patches/0004-feat-ssc-suspend-source-devices-across-system-sleep.patch
      ./patches/0005-feat-ssc-mount-correction-from-the-environment.patch
      ./patches/0006-feat-ssc-stream-only-while-a-target-device-reads-mot.patch
      ./patches/0007-feat-source-poll-idle-evdev-and-SSC-devices-less-oft.patch
      ./patches/0008-fix-xpad-give-the-Xbox-360-target-only-the-buttons-o.patch
      ./patches/0009-fix-XpadUinput-keep-sending-input-events-while-an-FF.patch
      ./patches/0010-fix-CompositeDevice-report-FF-effects-that-no-source.patch
    ];

    cargoDeps = rustPlatform.fetchCargoVendor {
      inherit (finalAttrs)
        pname
        version
        src
        patches
        ;
      hash = "sha256-F+k8SmaaNr6MERWM/TFOYSYIloeu8JveHmp1RmYCjkA=";
    };

    # mkDerivation skips the check phase of a cross build, so the tests run
    # after the build through the emulator of the host platform.
    env =
      previous.env or { }
      // lib.optionalAttrs cross {
        "CARGO_TARGET_${stdenv.hostPlatform.rust.cargoEnvVarTarget}_RUNNER" =
          stdenv.hostPlatform.emulator buildPackages;
      };
    postBuild = (previous.postBuild or "") + lib.optionalString cross "cargoCheckHook\n";

    postFixup = (previous.postFixup or "") + ''
      patchelf --add-rpath ${sscLibraryPath} "$out/bin/inputplumber"
      IFS=: read -ra directories <<< "${sscLibraryPath}"
      for soname in ${lib.escapeShellArgs sscSonames}; do
        found=0
        for directory in "''${directories[@]}"; do
          if [[ -e $directory/$soname ]]; then
            found=1
          fi
        done
        if ((found == 0)); then
          echo "InputPlumber loads $soname, but no directory of its runpath has it" >&2
          exit 1
        fi
      done
    '';
  }
)
