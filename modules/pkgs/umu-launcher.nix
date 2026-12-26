{
  symlinkJoin,
  umu-launcher,
  writeShellApplication,
}:
let
  run = writeShellApplication {
    name = "umu-run";
    text = ''
      # What runs in the folder of a game uses the Windows of that game. The
      # shell and the home screen would each give it another one.
      if [[ $(pwd -P)/ =~ ^(.*/Games/pc/[^/]+)/ ]]; then
        export WINEPREFIX="''${BASH_REMATCH[1]}/prefix"
      fi
      exec ${umu-launcher}/bin/umu-run "$@"
    '';
  };
in
symlinkJoin {
  inherit (umu-launcher) name;
  # The first path that has a file gives it.
  paths = [
    run
    umu-launcher
  ];
  meta.mainProgram = "umu-run";
}
