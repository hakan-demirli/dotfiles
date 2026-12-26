{
  pkgs,
}:
let
  source = ./src/oskd.c;
  protocols = "${pkgs.wlroots.src}/protocol";
in
pkgs.stdenv.mkDerivation {
  pname = "oskd";
  version = "0.1";
  dontUnpack = true;
  dontConfigure = true;
  nativeBuildInputs = [
    pkgs.pkg-config
    pkgs.wayland-scanner
  ];
  buildInputs = [
    pkgs.libxkbcommon
    pkgs.wayland
  ];
  buildPhase = ''
    runHook preBuild
    protocol=virtual-keyboard-unstable-v1
    wayland-scanner client-header ${protocols}/$protocol.xml $protocol-client-protocol.h
    wayland-scanner private-code ${protocols}/$protocol.xml $protocol-protocol.c
    $CC -O2 -Wall -Wextra -Werror -I. -o oskd \
      ${source} $protocol-protocol.c \
      $(pkg-config --cflags --libs wayland-client xkbcommon)
    runHook postBuild
  '';
  installPhase = ''
    runHook preInstall
    install -Dm755 oskd $out/bin/oskd
    runHook postInstall
  '';
  meta = {
    mainProgram = "oskd";
    platforms = pkgs.lib.platforms.linux;
  };
}
