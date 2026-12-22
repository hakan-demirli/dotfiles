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
      steam = "file://@root@/steam/{id}.json";
      hero = [
        "file://@root@/steam/{id}/library_hero_2x.jpg"
        "file://@root@/steam/{id}/library_hero.jpg"
      ];
      logo = [
        "file://@root@/steam/{id}/logo_2x.png"
        "file://@root@/steam/{id}/logo.png"
      ];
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
  # a file is offline. As the real ssh, it reads the input that it gets.
  mockSsh = pkgs.writeShellScriptBin "ssh" ''
    address=''${*: -2:1}
    [[ " $* " == *" BatchMode=yes "* && ''${*: -1} == rd-games.sh ]] || exit 2
    [[ -z $(cat) ]] || exit 2
    if [[ -e $MOCK_STATE/$address ]]; then
      cat "$MOCK_STATE/$address"
    else
      echo "ssh: connect to host $address port 22: No route to host" >&2
      exit 255
    fi
  '';
  # A logo as Steam gives it: a solid part in the middle of a clear picture,
  # with a faint pixel in a corner. Each row has another kind, so the check
  # reads all of them. The cut logo is the solid part and nothing more.
  logo = pkgs.writeText "logo.py" ''
    import struct
    import sys
    import zlib

    SIGNATURE = b"\x89PNG\r\n\x1a\n"
    WIDTH, HEIGHT = 7, 5
    SOLID_X, SOLID_Y = (2, 3, 4), (1, 2)
    FAINT = (6, 4)
    CHANNELS = {2: 3, 4: 2, 6: 4}


    def pixel(x, y, colour_type):
        solid = x in SOLID_X and y in SOLID_Y
        alpha = 255 if solid else 20 if (x, y) == FAINT else 0
        grey = 25 * x + 15 * y + 5
        if colour_type == 4:
            return bytes([grey, alpha])
        if colour_type == 2:
            return bytes([grey, 255 - grey, 7 * y])
        return bytes([grey, 255 - grey, 7 * y, alpha])


    def rows(colour_type, xs, ys):
        return [b"".join(pixel(x, y, colour_type) for x in xs) for y in ys]


    def packed(kind, row, above, step):
        out = bytearray([kind])
        for i, value in enumerate(row):
            left = row[i - step] if i >= step else 0
            corner = above[i - step] if i >= step else 0
            near = min((left, above[i], corner), key=lambda guess: abs(left + above[i] - corner - guess))
            out.append((value - (0, left, above[i], (left + above[i]) // 2, near)[kind]) & 255)
        return bytes(out)


    def chunk(kind, body):
        return struct.pack(">I", len(body)) + kind + body + struct.pack(">I", zlib.crc32(kind + body))


    def make(path, colour_type):
        step = CHANNELS[colour_type]
        data = b""
        above = bytes(WIDTH * step)
        for kind, row in enumerate(rows(colour_type, range(WIDTH), range(HEIGHT))):
            data += packed(kind, row, above, step)
            above = row
        with open(path, "wb") as file:
            file.write(
                SIGNATURE
                + chunk(b"IHDR", struct.pack(">IIBBBBB", WIDTH, HEIGHT, 8, colour_type, 0, 0, 0))
                + chunk(b"gAMA", struct.pack(">I", 45455))
                + chunk(b"tEXt", b"Comment\0a logo")
                + chunk(b"IDAT", zlib.compress(data))
                + chunk(b"IEND", b"")
            )


    def check(path, colour_type):
        with open(path, "rb") as file:
            data = file.read()
        assert data.startswith(SIGNATURE), "the cut logo is not a PNG"
        chunks = []
        offset = len(SIGNATURE)
        while offset < len(data):
            (length,) = struct.unpack_from(">I", data, offset)
            kind, body = data[offset + 4 : offset + 8], data[offset + 8 : offset + 8 + length]
            assert data[offset + 8 + length : offset + 12 + length] == struct.pack(">I", zlib.crc32(kind + body)), kind
            chunks.append((kind, body))
            offset += 12 + length
        assert [kind for kind, _ in chunks] == [b"IHDR", b"gAMA", b"IDAT", b"IEND"], chunks
        size = (len(SOLID_X), len(SOLID_Y), 8, colour_type, 0, 0, 0)
        assert struct.unpack(">IIBBBBB", chunks[0][1]) == size, chunks[0]
        solid = b"".join(b"\0" + row for row in rows(colour_type, SOLID_X, SOLID_Y))
        assert zlib.decompress(chunks[2][1]) == solid, "the cut logo has other pixels"


    {"make": make, "check": check}[sys.argv[1]](sys.argv[2], int(sys.argv[3]))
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

    # The input of the caller stays with the caller.
    python3 ${gameLibrary} sync <<< 'input that is not for the hosts'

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

    # The pictures of a game come from the Steam app with the given id, and replace the pictures that the game has.
    steam="$TMPDIR/steam"
    mkdir -p "$steam/7" "$steam/9" "$steam/10"
    printf 'the picture of the app' > "$steam/header.jpg"
    for app in 7 9 10; do
      jq -n --arg app "$app" --arg picture "file://$steam/header.jpg?t=1" \
        '{($app): {success: true, data: {name: "Tux Racer \($app)", header_image: $picture}}}' > "$steam/$app.json"
    done
    printf '%s\n' '{"8": {"success": false}}' > "$steam/8.json"
    # The app 7 has the wide picture in one size and the logo in two. The app 9
    # has a grey logo in one size only. The app 10 has a logo without alpha.
    printf 'the wide picture of the app' > "$steam/7/library_hero.jpg"
    python3 ${logo} make "$steam/7/logo_2x.png" 6
    printf 'the small logo of the app' > "$steam/7/logo.png"
    python3 ${logo} make "$steam/9/logo.png" 4
    python3 ${logo} make "$steam/10/logo.png" 2
    touch "$games/Tux Racer/cover.png"
    expect 'column("games").items | map(.art) == [null, null, null]'

    python3 ${gameLibrary} art "Tux Racer" 7
    test "$(cat "$games/Tux Racer/cover.jpg")" = 'the picture of the app'
    test ! -e "$games/Tux Racer/cover.png"
    test "$(cat "$games/Tux Racer/hero.jpg")" = 'the wide picture of the app'
    python3 ${logo} check "$games/Tux Racer/logo.png" 6
    expect 'column("games").items | map({art, hero, logo}) == [
      {art: null, hero: null, logo: null},
      {art: "\($ENV.root)/games/Tux Racer/cover.jpg", hero: "\($ENV.root)/games/Tux Racer/hero.jpg", logo: "\($ENV.root)/games/Tux Racer/logo.png"},
      {art: null, hero: null, logo: null}
    ]'

    # The pictures of a game of a system are not games of that system.
    python3 ${gameLibrary} art "Zelda" 7
    python3 ${logo} check "$switch/logo/Zelda.png" 6
    expect 'column("switch").items | map({title, art, hero, logo}) == [
      {title: "Mario Kart", art: null, hero: null, logo: null},
      {title: "Zelda", art: "\($ENV.root)/roms/switch/Zelda.jpg", hero: "\($ENV.root)/roms/switch/hero/Zelda.jpg", logo: "\($ENV.root)/roms/switch/logo/Zelda.png"}
    ]'

    # All the pictures of a game are of one app: the wide picture of the app 7 goes with the app 9, which has none.
    python3 ${gameLibrary} art "Tux Racer" 9
    test ! -e "$games/Tux Racer/hero.jpg"
    python3 ${logo} check "$games/Tux Racer/logo.png" 4
    expect 'column("games").items[1] | .hero == null and .logo == "\($ENV.root)/games/Tux Racer/logo.png"'

    # A logo without alpha has no clear edges to cut.
    python3 ${gameLibrary} art "pong" 10
    cmp "$games/pong/logo.png" "$steam/10/logo.png"
    rm "$games/pong"/cover.jpg "$games/pong"/logo.png

    # A game that is not on this device, an app that Steam does not have and a title in place of the id get no cover.
    if python3 ${gameLibrary} art "Doom" 7; then exit 1; fi
    if python3 ${gameLibrary} art "pong" 8; then exit 1; fi
    if python3 ${gameLibrary} art "pong" "Tux Racer"; then exit 1; fi
    test ! -e "$games/pong/cover.jpg"

    touch "$out"
  ''
