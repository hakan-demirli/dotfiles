{ pkgs }:
pkgs.runCommand "game-saves"
  {
    nativeBuildInputs = [
      pkgs.git
      pkgs.python3
    ];
    PROGRAM = ../../../home/common/pkgs/bin/game_saves.py;
    LEFT_OUT = ../../../home/common/pkgs/nix/src/game_saves_left_out;
  }
  ''
    python3 ${./game-saves.py}
    touch "$out"
  ''
