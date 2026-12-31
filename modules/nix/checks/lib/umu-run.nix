{ pkgs }:
let
  # Prints its places and its arguments, and what the service would find.
  program = ''
    printf '%s\n' "''${WINEPREFIX-none}" "''${XDG_CONFIG_HOME-none}" "''${XDG_DATA_HOME-none}" "$@"
    if [[ -n ''${GAME-} ]]; then
      ${pkgs.util-linux}/bin/flock --nonblock --exclusive "$GAME" true || echo "locked" >> "$TMPDIR/events"
    fi
    echo "game" >> "$TMPDIR/events"
    echo "''${PROTONPATH-none}" > "$TMPDIR/proton"
    exit "''${STATUS:-0}"
  '';
  mockUmu = pkgs.writeShellScriptBin "umu-run" program;
  mockNative = pkgs.writeShellScriptBin "native-game" program;
  mockSystemctl = pkgs.writeShellScriptBin "systemctl" ''
    echo "$*" >> "$TMPDIR/events"
    exit "''${SERVICE:-0}"
  '';
  proton = "/proton";
  umu = pkgs.callPackage ../../../pkgs/umu-launcher.nix {
    proton-ge-bin.steamcompattool = proton;
    umu-launcher = mockUmu;
  };
  emulator = pkgs.callPackage ../../../pkgs/emulator.nix {
    package = pkgs.writeShellScriptBin "emulator" program;
    platform = "switch";
  };
in
pkgs.runCommand "umu-run"
  {
    nativeBuildInputs = [
      umu
      emulator
      mockNative
      mockSystemctl
    ];
  }
  ''
    expect() {
      local directory=$1 expected=$2 actual
      shift 2
      : > "$TMPDIR/events"
      actual=$(cd "$directory" && "$@" ./game.exe "two words")
      if [[ $actual != "$expected"$'\n./game.exe\ntwo words' ]]; then
        printf '%s in %s gave:\n%s\n' "$1" "$directory" "$actual" >&2
        exit 1
      fi
    }
    events() {
      if [[ $(< "$TMPDIR/events") != "$1" ]]; then
        printf 'the events were:\n%s\n' "$(< "$TMPDIR/events")" >&2
        exit 1
      fi
    }
    sync="--user start game-saves.service"
    around="$sync"$'\ngame\n--user start --no-block game-saves.service'

    # A streaming host reaches its games through a link to the scratch disk.
    root=$(realpath "$TMPDIR")
    games="$root/scratch/emre/Games/pc"
    odd="Baldur's Gate [x] 悪魔城 🦇"
    mkdir -p "$games/Hades/x64" "$games/$odd" "$root/home/Desktop/Games/Old" "$root/home/Downloads"
    ln -s "$games" "$root/home/Desktop/Games/pc"

    # A launcher gives no prefix, and a shell gives its own.
    unset XDG_CONFIG_HOME XDG_DATA_HOME
    for shell in "" "$root/home/.local/share/wine"; do
      if [[ -n $shell ]]; then
        export WINEPREFIX=$shell
      fi
      for directory in "$games/Hades" "$root/home/Desktop/Games/pc/Hades" "$games/Hades/x64"; do
        expect "$directory" "$games/Hades/prefix"$'\nnone\nnone' umu-run
        events "$around"
      done
      expect "$games/$odd" "$games/$odd/prefix"$'\nnone\nnone' umu-run

      # Everything else keeps the prefix that it has now.
      for directory in "$root/home/Desktop/Games/Old" "$root/home/Downloads" "$games"; do
        expect "$directory" "''${shell:-none}"$'\nnone\nnone' umu-run
        events "game"
      done
    done
    unset WINEPREFIX

    # A Windows game gets the Proton of the package, and a shell can give another one.
    expect "$root/home/Downloads" $'none\nnone\nnone' umu-run
    test "$(< "$TMPDIR/proton")" = ${proton}
    PROTONPATH=/other expect "$root/home/Downloads" $'none\nnone\nnone' umu-run
    test "$(< "$TMPDIR/proton")" = /other

    # A native game has a home of its own.
    expect "$games/Hades" $'none\n'"$games/Hades/home/config"$'\n'"$games/Hades/home/data" game-run native-game
    test -d "$games/Hades/home/config" -a -d "$games/Hades/home/data"
    events "$around"
    expect "$root/home/Downloads" $'none\nnone\nnone' game-run native-game
    events "game"

    # An emulator keeps its places, and has a lock for the saves of its platform.
    export XDG_RUNTIME_DIR="$root/run"
    for directory in "$root/home/Downloads" "$games/Hades"; do
      GAME="$root/run/game-saves/switch" expect "$directory" $'none\nnone\nnone' emulator
      events "$sync"$'\nlocked\ngame\n--user start --no-block game-saves.service'
    done

    # The service does not get a game that runs, and gets it after that.
    GAME="$games/Hades" expect "$games/Hades" "$games/Hades/prefix"$'\nnone\nnone' umu-run
    grep -qx locked "$TMPDIR/events"
    ${pkgs.util-linux}/bin/flock --nonblock --exclusive "$games/Hades" true

    # A game starts without the service too, and its result is the result.
    SERVICE=1 expect "$games/Hades" "$games/Hades/prefix"$'\nnone\nnone' umu-run
    status=0
    (cd "$games/Hades" && STATUS=7 umu-run > /dev/null) || status=$?
    test "$status" = 7
    if game-run; then exit 1; fi
    if game-run --emulator switch; then exit 1; fi

    touch "$out"
  ''
