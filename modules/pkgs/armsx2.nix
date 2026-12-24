{
  appimageTools,
  fetchurl,
  lib,
}:
appimageTools.wrapType2 rec {
  pname = "armsx2";
  version = "3.0.4";
  src = fetchurl {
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
}
