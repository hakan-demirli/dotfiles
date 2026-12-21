{ pkgs }:
let
  gameLibrary = ../../../home/common/pkgs/bin/game_library.py;
  shell = "/bin/bash";
  stream = "/bin/stream-game";
  config = pkgs.writeText "game-library.json" (
    builtins.toJSON {
      library = "@root@/data/game-library/library.json";
      games = "@root@/games";
      inherit shell stream;
      systems = [
        {
          id = "switch";
          title = "Nintendo Switch";
          directory = "@root@/roms/switch";
          extensions = [
            "nsp"
            "xci"
          ];
          emulator = [
            "/bin/eden"
            "-f"
            "-g"
          ];
        }
        {
          id = "ps2";
          title = "PlayStation 2";
          directory = "@root@/roms/ps2";
          extensions = [ "iso" ];
          emulator = [
            "/bin/armsx2"
            "-batch"
            "--"
          ];
        }
      ];
      programs = [
        {
          title = "ARMSX2";
          command = [ "/bin/armsx2" ];
        }
        {
          title = "Eden";
          command = [
            "/bin/eden"
            "-f"
          ];
        }
      ];
      hosts = [
        {
          id = "desk-0";
          address = "desk-0.ts.example.test";
          desktop = true;
        }
        {
          id = "box-0";
          address = "box-0.ts.example.test";
          desktop = false;
        }
        {
          id = "off-0";
          address = "off-0.ts.example.test";
          desktop = true;
        }
        {
          id = "dark-0";
          address = "dark-0.ts.example.test";
          desktop = false;
        }
      ];
    }
  );
  # A host answers with the file of its address in $MOCK_STATE. A host without
  # a file is offline.
  mockSsh = pkgs.writeShellScriptBin "ssh" ''
    address=''${*: -2:1}
    [[ " $* " == *" BatchMode=yes "* && ''${*: -1} == rd-games.sh ]] || exit 2
    if [[ -e $MOCK_STATE/$address ]]; then
      cat "$MOCK_STATE/$address"
    else
      echo "ssh: connect to host $address port 22: No route to host" >&2
      exit 255
    fi
  '';
in
pkgs.runCommand "game-library"
  {
    nativeBuildInputs = [
      pkgs.coreutils
      pkgs.jq
      pkgs.python3
      mockSsh
    ];
  }
  ''
    export MOCK_STATE="$TMPDIR/hosts" GAME_LIBRARY_CONFIG="$TMPDIR/game-library.json" root="$TMPDIR"
    substitute ${config} "$GAME_LIBRARY_CONFIG" --subst-var root
    library="$TMPDIR/data/game-library/library.json"

    defs='def column($id): .columns[] | select(.id == $id); def titles($id): [column($id).items[].title];'
    expect() {
      local filter=$1
      shift
      if ! jq -e "$@" "$defs $filter" "$library" > /dev/null; then
        echo "game-library: the library does not match: $filter" >&2
        cat "$library" >&2
        exit 1
      fi
    }

    games="$TMPDIR/games"
    mkdir -p "$games/Tux Racer" "$games/pong" "$games/悪魔城 🦇" "$games/Notes" "$games/Celeste" "$games/Hollow Knight/support" \
      "$games/Fake/start.sh"
    touch "$games/Tux Racer/start.sh" "$games/pong/start.sh" "$games/悪魔城 🦇/start.sh" "$games/Notes/readme.txt" \
      "$games/Celeste/Celeste.sh" "$games/Hollow Knight/support/start.sh" "$games/start.sh"

    switch="$TMPDIR/roms/switch"
    mkdir -p "$switch/Saves.nsp"
    touch "$switch/Zelda.NSP" "$switch/Mario Kart.xci" "$switch/notes.txt" "$switch/Zelda.nsp.bak"

    mkdir -p "$MOCK_STATE"
    printf '%s\n' '["Zeta", "Desktop", "", "Two\nLines", "alpha", "Beta"]' > "$MOCK_STATE/desk-0.ts.example.test"
    printf '%s\n' '["Celeste", "Desktop", "Antichamber"]' > "$MOCK_STATE/box-0.ts.example.test"

    python3 ${gameLibrary} sync

    expect '[.columns[] | [.id, .kind]] == [
      ["games", "games"], ["desk-0", "host"], ["box-0", "host"], ["off-0", "host"], ["dark-0", "host"],
      ["switch", "system"], ["ps2", "system"], ["programs", "programs"]
    ]'

    expect 'column("games").items | map({id, title, command, directory}) == [
      {id: "games/pong", title: "pong", command: ["${shell}", "\($ENV.root)/games/pong/start.sh"], directory: "\($ENV.root)/games/pong"},
      {id: "games/Tux Racer", title: "Tux Racer", command: ["${shell}", "\($ENV.root)/games/Tux Racer/start.sh"], directory: "\($ENV.root)/games/Tux Racer"},
      {id: "games/悪魔城 🦇", title: "悪魔城 🦇", command: ["${shell}", "\($ENV.root)/games/悪魔城 🦇/start.sh"], directory: "\($ENV.root)/games/悪魔城 🦇"}
    ]'

    expect 'column("switch").items | map({title, command}) == [
      {title: "Mario Kart", command: ["/bin/eden", "-f", "-g", "\($ENV.root)/roms/switch/Mario Kart.xci"]},
      {title: "Zelda", command: ["/bin/eden", "-f", "-g", "\($ENV.root)/roms/switch/Zelda.NSP"]}
    ]'
    test -d "$TMPDIR/roms/ps2"
    expect 'column("ps2").items == []'

    expect 'column("programs").items | map({title, command}) == [
      {title: "ARMSX2", command: ["/bin/armsx2"]},
      {title: "Eden", command: ["/bin/eden", "-f"]}
    ]'

    expect 'titles("desk-0") == ["Desktop", "alpha", "Beta", "Zeta"]'
    expect 'titles("box-0") == ["Antichamber", "Celeste"]'
    expect 'titles("off-0") == ["Desktop"]'
    expect 'titles("dark-0") == []'
    expect '[.columns[] | select(.kind == "host") | .id as $host | .items[]
      | .command == ["${stream}", "start", $host, .title]
        and .release == ["${stream}", "stop", $host]
        and (.window | type == "string" and length > 0)
    ] | length == 7 and all'

    before=$(stat -c '%i %y' "$library")
    python3 ${gameLibrary} sync
    test "$(stat -c '%i %y' "$library")" = "$before"

    cp "$library" "$TMPDIR/previous.json"
    rm "$MOCK_STATE/desk-0.ts.example.test" "$MOCK_STATE/box-0.ts.example.test"
    printf '%s\n' '["Doom"]' > "$MOCK_STATE/off-0.ts.example.test"
    python3 ${gameLibrary} sync

    expect '[column("desk-0"), column("box-0")] == [$previous[0] | column("desk-0"), column("box-0")]' \
      --slurpfile previous "$TMPDIR/previous.json"
    expect 'titles("off-0") == ["Desktop", "Doom"]'
    expect 'titles("dark-0") == []'

    touch "$out"
  ''
