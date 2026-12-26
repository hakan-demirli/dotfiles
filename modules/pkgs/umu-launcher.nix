{
  callPackage,
  symlinkJoin,
  umu-launcher,
  writeShellApplication,
}:
let
  game-run = callPackage ./game-run.nix { };
  umu-run = writeShellApplication {
    name = "umu-run";
    text = ''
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
