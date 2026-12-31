{
  callPackage,
  proton-ge-bin,
  symlinkJoin,
  umu-launcher,
  writeShellApplication,
}:
let
  game-run = callPackage ./game-run.nix { };
  # Without a PROTONPATH, umu-run downloads UMU-Proton. That one has no FFmpeg of
  # its own, so the videos of a game need the files of a Steam client.
  umu-run = writeShellApplication {
    name = "umu-run";
    text = ''
      export PROTONPATH="''${PROTONPATH:-${proton-ge-bin.steamcompattool}}"
      exec ${game-run}/bin/game-run --windows ${umu-launcher}/bin/umu-run "$@"
    '';
  };
in
symlinkJoin {
  inherit (umu-launcher) name;
  # The first path that has a file gives it.
  paths = [
    umu-run
    game-run
    umu-launcher
  ];
  meta.mainProgram = "umu-run";
}
