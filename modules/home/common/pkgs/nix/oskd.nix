{
  pkgs,
}:
let
  source = ./src/oskd.c;
  focusSource = ./src/oskd_focus.c;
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
    for protocol in virtual-keyboard-unstable-v1 input-method-unstable-v2; do
      wayland-scanner client-header ${protocols}/$protocol.xml $protocol-client-protocol.h
      wayland-scanner private-code ${protocols}/$protocol.xml $protocol-protocol.c
    done
    $CC -O2 -Wall -Wextra -Werror -I. -o oskd \
      ${source} virtual-keyboard-unstable-v1-protocol.c \
      $(pkg-config --cflags --libs wayland-client xkbcommon)
    $CC -O2 -Wall -Wextra -Werror -I. -o oskd-focus \
      ${focusSource} input-method-unstable-v2-protocol.c \
      $(pkg-config --cflags --libs wayland-client)
    runHook postBuild
  '';
  installPhase = ''
    runHook preInstall
    install -Dm755 oskd $out/bin/oskd
    install -Dm755 oskd-focus $out/bin/oskd-focus
    runHook postInstall
  '';
  meta = {
    mainProgram = "oskd";
    platforms = pkgs.lib.platforms.linux;
  };
}
