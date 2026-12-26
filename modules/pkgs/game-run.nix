{
  coreutils,
  util-linux,
  writeShellApplication,
}:
writeShellApplication {
  name = "game-run";
  runtimeInputs = [
    coreutils
    util-linux
  ];
  text = builtins.readFile ./game-run.sh;
}
