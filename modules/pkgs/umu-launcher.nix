{
  coreutils,
  symlinkJoin,
  umu-launcher,
  util-linux,
  writeShellApplication,
}:
let
  game-run = writeShellApplication {
    name = "game-run";
    runtimeInputs = [
      coreutils
      util-linux
    ];
    text = builtins.readFile ./game-run.sh;
  };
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
