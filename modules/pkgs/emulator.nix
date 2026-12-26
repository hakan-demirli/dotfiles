# An emulator that starts with the newest saves of its games.
{
  callPackage,
  lib,
  symlinkJoin,
  writeShellApplication,
  package,
  platform,
}:
let
  game-run = callPackage ./game-run.nix { };
  run = writeShellApplication {
    name = package.meta.mainProgram;
    text = ''
      exec ${game-run}/bin/game-run --emulator ${platform} ${lib.getExe package} "$@"
    '';
  };
in
symlinkJoin {
  inherit (package) name;
  # The first path that has a file gives it.
  paths = [
    run
    package
  ];
  meta = { inherit (package.meta) mainProgram; };
}
