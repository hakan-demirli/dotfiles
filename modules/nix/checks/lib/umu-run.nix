{ pkgs }:
let
  mockUmu = pkgs.writeShellScriptBin "umu-run" ''
    printf '%s\n' "''${WINEPREFIX-none}" "$@"
  '';
  umu = pkgs.callPackage ../../../pkgs/umu-launcher.nix { umu-launcher = mockUmu; };
in
pkgs.runCommand "umu-run"
  {
    nativeBuildInputs = [ umu ];
  }
  ''
    expect() {
      local directory=$1 expected=$2 actual
      actual=$(cd "$directory" && umu-run ./game.exe "two words")
      if [[ $actual != "$expected"$'\n./game.exe\ntwo words' ]]; then
        printf 'umu-run in %s gave:\n%s\n' "$directory" "$actual" >&2
        exit 1
      fi
    }

    # A streaming host reaches its games through a link to the scratch disk.
    root=$(realpath "$TMPDIR")
    games="$root/scratch/emre/Games/pc"
    odd="Baldur's Gate [x] 悪魔城 🦇"
    mkdir -p "$games/Hades/x64" "$games/$odd" "$root/home/Desktop/Games/Old" "$root/home/Downloads"
    ln -s "$games" "$root/home/Desktop/Games/pc"

    # A launcher gives no prefix, and a shell gives its own.
    for shell in "" "$root/home/.local/share/wine"; do
      if [[ -n $shell ]]; then
        export WINEPREFIX=$shell
      fi
      expect "$games/Hades" "$games/Hades/prefix"
      expect "$root/home/Desktop/Games/pc/Hades" "$games/Hades/prefix"
      expect "$games/Hades/x64" "$games/Hades/prefix"
      expect "$games/$odd" "$games/$odd/prefix"

      # Everything else keeps the prefix that it has now.
      expect "$root/home/Desktop/Games/Old" "''${shell:-none}"
      expect "$root/home/Downloads" "''${shell:-none}"
      expect "$games" "''${shell:-none}"
    done

    touch "$out"
  ''
