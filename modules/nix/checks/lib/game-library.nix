{ pkgs }:
let
  gameLibrary = ../../../home/common/pkgs/bin/game_library.py;
  shell = "/bin/bash";
  stream = "/bin/stream-game";
  config = pkgs.writeText "game-library.json" (
    builtins.toJSON {
      library = "@root@/data/game-library/library.json";
      pictures = "@root@/data/game-library/pictures";
      matches = "@root@/data/game-library/steam.json";
      games = "@root@/games";
      inherit shell stream;
      steam = "@steam@/details?appids={id}";
      search = "@steam@/search?term={title}";
      hero = [
        "@steam@/pictures/{id}/library_hero_2x.jpg"
        "@steam@/pictures/{id}/library_hero.jpg"
      ];
      logo = [
        "@steam@/pictures/{id}/logo_2x.png"
        "@steam@/pictures/{id}/logo.png"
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
  # Steam, from the files of a folder: the apps that it finds for a title, the
  # details of an app and the pictures. It finds no app for a title without a
  # file, and it has no app and no picture without a file. It writes each
  # request to the file requests. It gives no answer for an address that has a
  # word of the file down in it.
  steam = pkgs.writeText "steam.py" ''
    import json
    import sys
    from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
    from pathlib import Path
    from urllib.parse import parse_qs, unquote, urlsplit

    ROOT = Path(sys.argv[1])


    class Steam(BaseHTTPRequestHandler):
        def do_GET(self):
            with (ROOT / "requests").open("a") as requests:
                requests.write(unquote(self.path) + "\n")
            down = ROOT / "down"
            if down.exists() and any(word in self.path for word in down.read_text().split()):
                return self.answer(503, b"")
            url = urlsplit(self.path)
            query = parse_qs(url.query)
            if url.path == "/search":
                found = ROOT / "search" / f"{query['term'][0]}.json"
                return self.answer(200, found.read_bytes() if found.exists() else b'{"total": 0, "items": []}')
            if url.path == "/details":
                app = query["appids"][0]
                details = ROOT / "apps" / f"{app}.json"
                none = json.dumps({app: {"success": False}}).encode()
                return self.answer(200, details.read_bytes() if details.exists() else none)
            picture = ROOT / unquote(url.path).lstrip("/")
            if url.path.startswith("/pictures/") and picture.is_file():
                return self.answer(200, picture.read_bytes())
            self.answer(404, b"")

        def answer(self, status, body):
            self.send_response(status)
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)

        def log_message(self, *arguments):
            pass


    server = ThreadingHTTPServer(("127.0.0.1", 0), Steam)
    (ROOT / "port").write_text(str(server.server_address[1]))
    server.serve_forever()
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
    library="$TMPDIR/data/game-library/library.json"
    matches="$TMPDIR/data/game-library/steam.json"
    pictures="$TMPDIR/data/game-library/pictures"

    steam="$TMPDIR/steam"
    mkdir -p "$steam/search" "$steam/apps" "$steam/pictures"
    touch "$steam/requests"
    python3 ${steam} "$steam" &
    server=$!
    for _ in $(seq 1 100); do
      [[ -s $steam/port ]] && break
      sleep 0.1
    done
    address="http://127.0.0.1:$(cat "$steam/port")"
    substitute ${config} "$GAME_LIBRARY_CONFIG" --subst-var root --subst-var-by steam "$address"

    defs='def column($id): .columns[] | select(.id == $id); def titles($id): [column($id).items[].title];
      def game($id): .columns[].items[] | select(.id == $id) | {art, hero, logo};
      def app($id; $file): "\($ENV.root)/data/game-library/pictures/\($id)/\($file)";'
    expect() {
      local filter=$1
      shift
      if ! jq -e "$@" "$defs $filter" "$library" > /dev/null; then
        echo "game-library: the library does not match: $filter" >&2
        cat "$library" >&2
        exit 1
      fi
    }
    expect_matches() {
      if ! jq -e "$1" "$matches" > /dev/null; then
        echo "game-library: the apps of the titles do not match: $1" >&2
        cat "$matches" >&2
        exit 1
      fi
    }
    # The number of the requests to Steam that have a word in their address.
    requests() {
      grep -c -- "$1" "$steam/requests" || true
    }
    found() {
      local title=$1
      shift
      jq -n '{total: ($ARGS.positional | length), items: [$ARGS.positional[] | split("|") | {type: .[0], id: (.[1] | tonumber), name: .[2]}]}' \
        --args "$@" > "$steam/search/$title.json"
    }
    details() {
      jq -n --arg app "$1" --arg picture "$address/pictures/$2?t=1" \
        '{($app): {success: true, data: {name: "Tux Racer \($app)", header_image: $picture}}}' > "$steam/apps/$1.json"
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

    # The app 7 has the wide picture in one size and the logo in two. The app 9
    # has a grey logo in one size only. The app 10 has a logo without alpha.
    # Steam does not have the app 8.
    mkdir -p "$steam/pictures/7" "$steam/pictures/9" "$steam/pictures/10"
    printf 'the picture of the app' > "$steam/pictures/header.jpg"
    for app in 7 9 10; do
      details "$app" header.jpg
    done
    printf 'the wide picture of the app' > "$steam/pictures/7/library_hero.jpg"
    python3 ${logo} make "$steam/pictures/7/logo_2x.png" 6
    printf 'the small logo of the app' > "$steam/pictures/7/logo.png"
    python3 ${logo} make "$steam/pictures/9/logo.png" 4
    python3 ${logo} make "$steam/pictures/10/logo.png" 2

    # The app with the name of the title is the game: with other case, signs
    # and accents, and after an app with a longer name. Without one, it is the
    # first app whose name starts with the words of the title. A thing of
    # Steam that is not an app, and an app with another name, are not the game.
    found "Tux Racer" "app|7|Tux Racer"
    found "pong" "sub|99|pong" "app|12|Pong Quest" "app|9|PONG™"
    found "悪魔城 🦇" "app|7|悪魔城"
    found "Celeste" "app|13|Celestial" "app|10|Céleste: Farewell" "app|12|Celeste Classic"
    found "Zelda" "app|13|Zelda's Adventure" "app|12|The Legend of Zelda"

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

    # Every game has the pictures of its Steam app: a game of this device, a
    # game of a system and a game of a host. Two games with one app have the
    # same pictures. A program and the desktop of a host are not games.
    expect_matches '. == {chosen: {}, found: {
      "Antichamber": null, "Beta": null, "Celeste": 10, "Mario Kart": null, "Tux Racer": 7,
      "Zelda": null, "Zeta": null, "alpha": null, "pong": 9, "悪魔城 🦇": 7
    }}'
    expect 'column("games").items | map({art, hero, logo}) == [
      {art: app(9; "cover.jpg"), hero: null, logo: app(9; "logo.png")},
      {art: app(7; "cover.jpg"), hero: app(7; "hero.jpg"), logo: app(7; "logo.png")},
      {art: app(7; "cover.jpg"), hero: app(7; "hero.jpg"), logo: app(7; "logo.png")}
    ]'
    expect 'game("box-0/Celeste") == {art: app(10; "cover.jpg"), hero: null, logo: app(10; "logo.png")}'
    expect '[.columns[].items[] | select(.art or .hero or .logo)] | length == 4'
    test "$(cat "$pictures/7/cover.jpg")" = 'the picture of the app'
    test "$(cat "$pictures/7/hero.jpg")" = 'the wide picture of the app'
    # The logo has no clear edges, and a logo without alpha has none to cut.
    python3 ${logo} check "$pictures/7/logo.png" 6
    python3 ${logo} check "$pictures/9/logo.png" 4
    cmp "$pictures/10/logo.png" "$steam/pictures/10/logo.png"
    test "$(requests /search)" = 10
    test "$(requests /details)" = 3
    test "$(requests 'term=Desktop')" = 0

    # Steam gets one question for a title, also for a title that it does not have.
    before=$(stat -c '%i %y' "$library")
    asked=$(requests /)
    python3 ${gameLibrary} sync
    test "$(stat -c '%i %y' "$library")" = "$before"
    test "$(requests /)" = "$asked"

    cp "$library" "$TMPDIR/previous.json"
    rm "$MOCK_STATE/desk-0.ts.example.test" "$MOCK_STATE/box-0.ts.example.test"
    printf '%s\n' '["Doom"]' > "$MOCK_STATE/off-0.ts.example.test"
    python3 ${gameLibrary} sync

    expect '[column("desk-0"), column("box-0")] == [$previous[0] | column("desk-0"), column("box-0")]' \
      --slurpfile previous "$TMPDIR/previous.json"
    expect 'titles("off-0") == ["Desktop", "Doom"]'
    expect 'titles("dark-0") == []'

    # A picture that the user put next to a game is above the picture from Steam.
    touch "$games/Tux Racer/cover.png"
    mkdir "$switch/hero"
    touch "$switch/hero/Zelda.jpg"
    python3 ${gameLibrary} sync
    expect 'game("games/Tux Racer") == {art: "\($ENV.root)/games/Tux Racer/cover.png", hero: app(7; "hero.jpg"), logo: app(7; "logo.png")}'
    expect 'game("switch/Zelda") == {art: null, hero: "\($ENV.root)/roms/switch/hero/Zelda.jpg", logo: null}'

    # The user chooses the app of a game, also of a game of a host, and that
    # Steam does not have a game. The choice is above the answer of the search.
    python3 ${gameLibrary} art "Zelda" 7
    python3 ${gameLibrary} art "Doom" 9
    python3 ${gameLibrary} art "Tux Racer" none
    expect_matches '.chosen == {"Doom": 9, "Tux Racer": null, "Zelda": 7} and .found["Tux Racer"] == 7'
    expect 'game("switch/Zelda") == {art: app(7; "cover.jpg"), hero: "\($ENV.root)/roms/switch/hero/Zelda.jpg", logo: app(7; "logo.png")}'
    expect 'game("off-0/Doom") == {art: app(9; "cover.jpg"), hero: null, logo: app(9; "logo.png")}'
    expect 'game("games/Tux Racer") == {art: "\($ENV.root)/games/Tux Racer/cover.png", hero: null, logo: null}'
    expect 'game("games/悪魔城 🦇") == {art: app(7; "cover.jpg"), hero: app(7; "hero.jpg"), logo: app(7; "logo.png")}'

    # The choice of an app gets its pictures again. A sync gets only the pictures that are not there.
    printf 'the new picture of the app' > "$steam/pictures/header.jpg"
    python3 ${gameLibrary} sync
    test "$(cat "$pictures/9/cover.jpg")" = 'the picture of the app'
    python3 ${gameLibrary} art "pong" 9
    test "$(cat "$pictures/9/cover.jpg")" = 'the new picture of the app'

    # A game that is not in the library, an app that Steam does not have and a title in place of the id change nothing.
    cp "$matches" "$TMPDIR/matches.json"
    if python3 ${gameLibrary} art "Quake" 7; then exit 1; fi
    if python3 ${gameLibrary} art "pong" 8; then exit 1; fi
    if python3 ${gameLibrary} art "pong" "Tux Racer"; then exit 1; fi
    cmp "$matches" "$TMPDIR/matches.json"
    test ! -e "$pictures/8"

    # While Steam gives no answer, the library has the new games without
    # pictures, and the sync stops at the first question. A game whose pictures
    # did not all come has none of them. The next sync gets what is not there.
    mkdir -p "$games/Newer" "$games/Newest" "$steam/pictures/14" "$steam/pictures/15"
    touch "$games/Newer/start.sh" "$games/Newest/start.sh"
    found "Newer" "app|14|Newer"
    found "Newest" "app|15|Newest"
    details 14 header.jpg
    details 15 header.jpg
    printf 'the wide picture of the app' > "$steam/pictures/14/library_hero.jpg"
    echo / > "$steam/down"
    asked=$(requests /)
    python3 ${gameLibrary} sync
    test "$(requests /)" = "$((asked + 1))"
    expect 'game("games/Newer") == {art: null, hero: null, logo: null}'
    expect_matches '.found | has("Newer") or has("Newest") | not'

    echo /pictures/14/logo > "$steam/down"
    python3 ${gameLibrary} sync
    expect_matches '.found.Newer == 14 and (.found | has("Newest") | not)'
    test ! -e "$pictures/14"
    expect 'game("games/Newer") == {art: null, hero: null, logo: null}'

    rm "$steam/down"
    python3 ${gameLibrary} sync
    expect 'game("games/Newer") == {art: app(14; "cover.jpg"), hero: app(14; "hero.jpg"), logo: null}'
    expect 'game("games/Newest") == {art: app(15; "cover.jpg"), hero: null, logo: null}'
    test -z "$(find "$pictures" -mindepth 1 -maxdepth 1 -name '.*')"

    # Without Steam, the library has the games.
    kill "$server"
    wait "$server" || true
    mkdir "$games/Last"
    touch "$games/Last/start.sh"
    python3 ${gameLibrary} sync
    expect 'column("games").items | map(.title) == ["Last", "Newer", "Newest", "pong", "Tux Racer", "悪魔城 🦇"]'
    expect 'game("games/Newer") == {art: app(14; "cover.jpg"), hero: app(14; "hero.jpg"), logo: null}'

    # The apps that the user chose do not go when their file is damaged: the sync stops.
    cp "$library" "$TMPDIR/previous.json"
    echo '{"chosen": {"pong": "nine"}, "found": {}}' > "$matches"
    if python3 ${gameLibrary} sync; then exit 1; fi
    cmp "$library" "$TMPDIR/previous.json"

    touch "$out"
  ''
