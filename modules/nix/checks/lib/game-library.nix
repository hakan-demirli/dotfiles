{ pkgs }:
let
  gameLibrary = ../../../home/common/pkgs/bin/game_library.py;
  shell = "/bin/bash";
  stream = "/bin/stream-game";
  config = pkgs.writeText "game-library.json" (
    builtins.toJSON {
      library = "@root@/data/game-library/library.json";
      pictures = "@root@/data/game-library/pictures";
      matches = "@root@/data/game-library/matches.json";
      games = "@root@/games";
      inherit shell stream;
      pace = 0;
      budget = 50;
      steam = {
        search = "@stores@/steam/search?term={title}";
        items = "@stores@/steam/items?input_json={input}";
        picture = "@stores@/pictures/{path}";
        servers = "@stores@/steam/servers";
        socket = "ws://{endpoint}/steam/cmsocket/";
        logo = [
          "@stores@/pictures/steam/{id}/logo_2x.png"
          "@stores@/pictures/steam/{id}/logo.png"
        ];
      };
      nintendo = {
        search = "@stores@/nintendo/search?q={title}";
        games = "@stores@/nintendo/games?ids={ids}&count={count}";
        thumbnails."Nintendo 64" = "n64";
        names = "@stores@/thumbnails/{system}/names.json";
        logo = "@stores@/thumbnails/{system}/{path}";
      };
      playstation = {
        search = "@stores@/playstation/search/{title}";
        product = "@stores@/playstation/product?id={id}";
        headers.x-psn-store-locale-override = "en-US";
      };
      gog = {
        search = "@stores@/gog/search?query=like:{title}";
        game = "@stores@/gog/games/{id}";
      };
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
          title = "Browser";
          command = [ "/bin/browser" ];
          icon = "public";
          controls = "desktop";
        }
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
  # The stores, from the files of a folder: the games that a store finds for
  # a title, the pictures that it tells for a game, and the pictures. A store
  # finds no game for a title without a file, and it has no game and no
  # picture without a file. It writes each request to the file requests. It
  # gives no answer for an address that has a word of the file down in it,
  # and it refuses an address that has a word of the file refusing in it.
  # It is a server of Steam too: over a web socket, it accepts the user
  # without an account and gives the info of the apps that have a file. It
  # sends the info as the real servers can: after a question if the client is
  # there, in two parts, and packed together with another message.
  stores = pkgs.writeText "stores.py" ''
    import base64
    import gzip
    import hashlib
    import json
    import struct
    import sys
    from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
    from pathlib import Path
    from urllib.parse import parse_qs, unquote, urlsplit

    ROOT = Path(sys.argv[1])
    ANONYMOUS = (1 << 56) | (10 << 52)
    SESSION = 5


    def varint(number):
        out = b""
        while number > 0x7F:
            out += bytes([number & 0x7F | 0x80])
            number >>= 7
        return out + bytes([number])


    def field(number, kind, payload):
        return varint(number << 3 | kind) + payload


    def packed(data):
        return varint(len(data)) + data


    def fields(data):
        out = {}
        at = 0

        def number():
            nonlocal at
            value = shift = 0
            while True:
                byte = data[at]
                at += 1
                value |= (byte & 0x7F) << shift
                shift += 7
                if byte < 0x80:
                    return value

        while at < len(data):
            key = number()
            if key & 7 == 0:
                value = number()
            elif key & 7 == 1:
                value = struct.unpack_from("<Q", data, at)[0]
                at += 8
            else:
                length = number()
                value = data[at : at + length]
                at += length
            out.setdefault(key >> 3, []).append(value)
        return out


    def message(kind, header, body):
        return struct.pack("<II", kind | 0x80000000, len(header)) + header + body


    def named(file, address):
        return (ROOT / file).exists() and any(word in address for word in (ROOT / file).read_text().split())


    def read(file, none):
        return json.loads((ROOT / file).read_text()) if (ROOT / file).exists() else none


    class Stores(BaseHTTPRequestHandler):
        def do_GET(self):
            with (ROOT / "requests").open("a") as requests:
                requests.write(unquote(self.path) + "\n")
            if named("down", self.path):
                return
            if named("refusing", self.path):
                return self.answer(429, b"")
            url = urlsplit(self.path)
            query = parse_qs(url.query)
            path = unquote(url.path)
            if path == "/steam/servers":
                here = f"127.0.0.1:{self.server.server_address[1]}"
                return self.tell(
                    {"response": {"serverlist": [{"endpoint": "127.0.0.1:1", "type": "netfilter"}, {"endpoint": here, "type": "websockets"}]}}
                )
            if path == "/steam/cmsocket/":
                return self.steam()
            if path == "/steam/search":
                return self.tell(read(f"steam/search/{query['term'][0]}.json", {"total": 0, "items": []}))
            if path == "/steam/items":
                apps = [item["appid"] for item in json.loads(query["input_json"][0])["ids"]]
                return self.tell(
                    {"response": {"store_items": [read(f"steam/apps/{app}.json", {"appid": 0, "success": 15}) for app in apps]}}
                )
            if path == "/nintendo/search":
                return self.tell(read(f"nintendo/search/{query['q'][0]}.json", {"response": {"docs": []}}))
            if path == "/nintendo/games":
                games = [read(f"nintendo/games/{id}.json", None) for id in query["ids"][0].replace('"', "").split(" OR ")]
                if int(query["count"][0]) != len(games):
                    return self.answer(400, b"")
                return self.tell({"response": {"docs": [game for game in games if game is not None]}})
            if path.startswith("/playstation/search/"):
                return self.tell(read(f"{path[1:]}.json", {"links": []}))
            if path == "/playstation/product":
                if self.headers.get("x-psn-store-locale-override") != "en-US":
                    return self.answer(400, b"")
                return self.tell(read(f"playstation/products/{query['id'][0]}.json", {"data": {"productRetrieve": None}}))
            if path == "/gog/search":
                return self.tell(read(f"gog/search/{query['query'][0].removeprefix('like:')}.json", {"products": []}))
            picture = ROOT / path.lstrip("/")
            if path.startswith("/gog/games/") and picture.is_file():
                return self.answer(200, picture.read_bytes())
            if path.startswith(("/pictures/", "/thumbnails/")) and picture.is_file():
                return self.answer(200, picture.read_bytes())
            self.answer(404, b"")

        def steam(self):
            sign = hashlib.sha1((self.headers["Sec-WebSocket-Key"] + "258EAFA5-E914-47DA-95CA-C5AB0DC85B11").encode()).digest()
            self.send_response(101)
            self.send_header("Upgrade", "websocket")
            self.send_header("Connection", "Upgrade")
            self.send_header("Sec-WebSocket-Accept", base64.b64encode(sign).decode())
            self.end_headers()
            while True:
                kind, data = self.frame()
                if kind != 2:
                    continue
                kind, length = struct.unpack_from("<II", data)
                header, body = fields(data[8 : 8 + length]), fields(data[8 + length :])
                if kind == 5514 | 0x80000000:
                    accepted = header[1] == [ANONYMOUS] and header[2] == [0] and body[1] == [65580]
                    self.send(2, message(751, field(1, 1, struct.pack("<Q", ANONYMOUS | 77)) + field(2, 0, varint(SESSION)), field(1, 0, varint(1 if accepted else 5))))
                elif kind == 8903 | 0x80000000 and header[2] == [SESSION]:
                    info = b""
                    for app in (fields(app)[1][0] for app in body[2]):
                        file = ROOT / "steam" / "info" / str(app)
                        if file.exists():
                            info += field(1, 2, packed(field(1, 0, varint(app)) + field(5, 2, packed(file.read_bytes() + b"\0"))))
                        else:
                            info += field(2, 0, varint(app))
                    together = b"".join(struct.pack("<I", len(each)) + each for each in (message(5501, b"", b""), message(8904, b"", info)))
                    multi = message(1, b"", field(1, 0, varint(len(together))) + field(2, 2, packed(gzip.compress(together))))
                    self.send(9, b"there?")
                    self.send(2, multi[:20], last=False)
                    self.send(0, multi[20:])
                elif kind == 706 | 0x80000000:
                    return

        def frame(self):
            first, second = self.rfile.read(2)
            length = second & 0x7F
            if length == 126:
                length = struct.unpack(">H", self.rfile.read(2))[0]
            mask = self.rfile.read(4)
            return first & 0x0F, bytes(byte ^ mask[place % 4] for place, byte in enumerate(self.rfile.read(length)))

        def send(self, kind, payload, last=True):
            size = bytes([len(payload)]) if len(payload) < 126 else bytes([126]) + struct.pack(">H", len(payload))
            self.wfile.write(bytes([kind | (0x80 if last else 0)]) + size + payload)
            self.wfile.flush()

        def tell(self, content):
            self.answer(200, json.dumps(content).encode())

        def answer(self, status, body):
            self.send_response(status)
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)

        def log_message(self, *arguments):
            pass


    server = ThreadingHTTPServer(("127.0.0.1", 0), Stores)
    (ROOT / "port").write_text(str(server.server_address[1]))
    server.serve_forever()
  '';
  # The titles of games, the names that a store answers with, and the name of
  # the game: the name that fits the title best, or no name.
  names = pkgs.writeText "names.py" ''
    import importlib.util
    import sys

    CASES = [
        ("Hades", ["Hades II", "Hades - Original Soundtrack", "Hades"], "Hades"),
        ("Control", ["CONTROL Resonant", "Control Ultimate Edition", "Control"], "Control"),
        ("Okami", ["Okami Quest", "OKAMI HD", "Okami: Zero"], "OKAMI HD"),
        ("Dark Souls", ["DARK SOULS™ III", "DARK SOULS™: REMASTERED"], "DARK SOULS™: REMASTERED"),
        ("Baldurs Gate 3", ["Baldur’s Gate 3"], "Baldur’s Gate 3"),
        ("Witcher 3", ["The Witcher 3: Wild Hunt"], "The Witcher 3: Wild Hunt"),
        ("Sekiro", ["Sekiro™: Shadows Die Twice - GOTY Edition"], "Sekiro™: Shadows Die Twice - GOTY Edition"),
        ("Final Fantasy X", ["FINAL FANTASY XIV Online", "FINAL FANTASY X/X-2 HD Remaster"], "FINAL FANTASY X/X-2 HD Remaster"),
        ("GTA V", ["Grand Theft Auto IV", "Grand Theft Auto V Enhanced"], "Grand Theft Auto V Enhanced"),
        ("Spider-Man", ["Marvel’s Spider-Man 2", "Marvel’s Spider-Man Remastered"], "Marvel’s Spider-Man Remastered"),
        ("Stalker 2", ["S.T.A.L.K.E.R. 2: Heart of Chornobyl"], "S.T.A.L.K.E.R. 2: Heart of Chornobyl"),
        ("Skyrim", ["Skyrim Script Extender (SKSE)", "The Elder Scrolls V: Skyrim Special Edition"], "The Elder Scrolls V: Skyrim Special Edition"),
        (
            "RESONANCE OF FATE - END OF ETERNITY - ER",
            ["RESONANCE OF FATE™/END OF ETERNITY™ 4K/HD EDITION", "RESONANCE OF FATE™/END OF ETERNITY™ ENHANCED REMASTER"],
            "RESONANCE OF FATE™/END OF ETERNITY™ ENHANCED REMASTER",
        ),
        ("Mario Kart (USA) [v2]", ["Mario Kart Tour", "Mario Kart™"], "Mario Kart™"),
        ("Minecraft", ["Minecraft Dungeons", "Minecraft Legends"], None),
        ("Tears of the Kingdom", ["Tears of the Lost Kingdom"], None),
        ("Animal Crossing", ["Yu Crossing Animals"], None),
        ("🦇", ["Bat"], None),
    ]

    spec = importlib.util.spec_from_file_location("game_library", sys.argv[1])
    library = importlib.util.module_from_spec(spec)
    sys.modules[spec.name] = library
    spec.loader.exec_module(library)
    for title, answer, name in CASES:
        game = library.closest(title, [library.Named(str(place), each) for place, each in enumerate(answer)])
        assert (None if game is None else game.name) == name, (title, game)
  '';
  # A logo as a store gives it: a solid part in the middle of a clear picture,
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
    matches="$TMPDIR/data/game-library/matches.json"
    pictures="$TMPDIR/data/game-library/pictures"

    python3 ${names} ${gameLibrary}

    stores="$TMPDIR/stores"
    mkdir -p "$stores"/steam/{search,apps,info} "$stores"/nintendo/{search,games} "$stores"/playstation/{search,products} \
      "$stores"/gog/{search,games} "$stores"/pictures/{steam,nintendo,playstation,gog} "$stores/thumbnails/n64/Named_Logos"
    touch "$stores/requests"
    python3 ${stores} "$stores" &
    server=$!
    for _ in $(seq 1 100); do
      [[ -s $stores/port ]] && break
      sleep 0.1
    done
    address="http://127.0.0.1:$(cat "$stores/port")"
    substitute ${config} "$GAME_LIBRARY_CONFIG" --subst-var root --subst-var-by stores "$address"

    defs='def column($id): .columns[] | select(.id == $id); def titles($id): [column($id).items[].title];
      def game($id): .columns[].items[] | select(.id == $id) | {art, hero, logo};
      def kept($store; $id; $file): "\($ENV.root)/data/game-library/pictures/\($store)/\($id)/\($file)";
      def app($id; $file): kept("steam"; $id; $file);
      def found: .found | map_values(map_values(.game));'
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
      if ! jq -e "$defs $1" "$matches" > /dev/null; then
        echo "game-library: the games of the titles do not match: $1" >&2
        cat "$matches" >&2
        exit 1
      fi
    }
    change_matches() {
      jq "$1" "$matches" > "$TMPDIR/changed.json"
      mv "$TMPDIR/changed.json" "$matches"
    }
    # The number of the requests to the stores that have a word in their address.
    requests() {
      grep -c -- "$1" "$stores/requests" || true
    }
    # The apps that Steam finds for the words of a title, and the pictures
    # that it tells for an app.
    found() {
      local title=$1
      shift
      jq -n '{total: ($ARGS.positional | length), items: [$ARGS.positional[] | split("|") | {type: .[0], id: (.[1] | tonumber), name: .[2]}]}' \
        --args "$@" > "$stores/steam/search/$title.json"
    }
    app() {
      local id=$1
      shift
      jq -n --argjson app "$id" '{appid: $app, success: 1, name: "Tux Racer \($app)",
        assets: ({asset_url_format: "steam/\($app)/''${FILENAME}?t=1"} + ([$ARGS.positional[] | split("=") | {(.[0]): .[1]}] | add // {}))}' \
        --args "$@" > "$stores/steam/apps/$id.json"
    }
    # The games that the store of Nintendo finds for the words of a title,
    # some with the day of their release and their system.
    nintendo() {
      local title=$1
      shift
      jq -n '{response: {docs: [$ARGS.positional[] | split("|")
        | {fs_id: .[0], title: .[1]} + if .[2] then {date_from: .[2], system_names_txt: [.[3]]} else {} end]}}' \
        --args "$@" > "$stores/nintendo/search/$title.json"
    }
    # The products that the store of PlayStation finds for the words of a
    # title, and the pictures of a product: the ones of the product first.
    playstation() {
      local title=$1
      shift
      jq -n '{links: [$ARGS.positional[] | split("|") | {top_category: .[0], id: .[1], name: .[2], release_date: .[3]}]}' \
        --args "$@" > "$stores/playstation/search/$title.json"
    }
    product() {
      local id=$1 name=$2
      shift 2
      jq -n --arg name "$name" --arg pictures "$address/pictures/playstation" '
        def media($of): [$ARGS.positional[] | split("|") | select(.[0] == $of) | {type: .[1], role: .[2], url: "\($pictures)/\(.[3])"}];
        {data: {productRetrieve: {name: $name, media: media("product"), concept: {media: media("concept")}}}}' \
        --args "$@" > "$stores/playstation/products/$id.json"
    }

    games="$TMPDIR/games"
    mkdir -p "$games/Tux Racer" "$games/pong" "$games/悪魔城 🦇" "$games/Notes" "$games/Celeste" "$games/Hollow Knight/support" \
      "$games/Fake/start.sh"
    touch "$games/Tux Racer/start.sh" "$games/pong/start.sh" "$games/悪魔城 🦇/start.sh" "$games/Notes/readme.txt" \
      "$games/Celeste/Celeste.sh" "$games/Hollow Knight/support/start.sh" "$games/start.sh"

    switch="$TMPDIR/roms/switch"
    mkdir -p "$switch/Saves.nsp"
    touch "$switch/Zelda.NSP" "$switch/Mario Kart.xci" "$switch/Ocarina of Time (USA).xci" "$switch/notes.txt" "$switch/Zelda.nsp.bak"

    mkdir -p "$MOCK_STATE"
    printf '%s\n' '["Zeta", "Desktop", "", "Two\nLines", "alpha", "Beta"]' > "$MOCK_STATE/desk-0.ts.example.test"
    printf '%s\n' '["Celeste", "Desktop", "Antichamber"]' > "$MOCK_STATE/box-0.ts.example.test"

    # The app 7 has the wide picture in one size and the logo in two. The app 9
    # has a grey logo in one size only. The app 10 has a logo without alpha.
    # Steam does not have the app 8.
    for app in 7 9 10; do
      mkdir "$stores/pictures/steam/$app"
      printf 'the picture of the app' > "$stores/pictures/steam/$app/header.jpg"
    done
    app 7 header=header.jpg library_hero=library_hero.jpg
    app 9 header=header.jpg
    app 10 header=header.jpg
    printf 'the wide picture of the app' > "$stores/pictures/steam/7/library_hero.jpg"
    python3 ${logo} make "$stores/pictures/steam/7/logo_2x.png" 6
    printf 'the small logo of the app' > "$stores/pictures/steam/7/logo.png"
    python3 ${logo} make "$stores/pictures/steam/9/logo.png" 4
    python3 ${logo} make "$stores/pictures/steam/10/logo.png" 2

    # A store gets the words of a title, and the game is the one whose name
    # fits the title: with other case, signs and accents, and after a game
    # with another name. A thing of a store that is not a game is not the game.
    found "tux racer" "app|7|Tux Racer"
    found "pong" "sub|99|pong" "app|12|Pong Quest" "app|9|PONG™"
    found "悪魔城" "app|7|悪魔城"
    found "celeste" "app|13|Celestial" "app|12|Celeste Mountain" "app|10|Céleste: Farewell"
    found "zelda" "app|13|Zelda's Adventure" "app|12|The Legend of Zelda"

    # The store of Nintendo has a picture in a small size and, for some
    # games, in a large one. It has no logo: the game of an old system has
    # one in the thumbnails of that system, where some files are only links.
    nintendo "mario kart" "41|Mario Kart Tour" "40|Mario Kart™"
    nintendo "ocarina of time" "31|The Legend of Zelda: Ocarina of Time 3D" "30|The Legend of Zelda: Ocarina of Time"
    # Two games of a store can have one name: an old game and the new game
    # that was made from it. The game is the newest one. The game of an
    # emulated system is the one for that system.
    nintendo "beta" "60|Beta|2007-02-23T00:00:00Z|Nintendo 64" "61|Beta|2026-11-05T00:00:00Z|Nintendo Switch 2"
    nintendo "zelda" "71|Zelda|2026-11-05T00:00:00Z|Nintendo Switch 2" "70|Zelda|2017-03-03T00:00:00Z|Nintendo Switch"
    jq -n --arg picture "$address/pictures/nintendo/kart_image500w.jpg" \
      '{fs_id: "40", title: "Mario Kart™", system_names_txt: ["Nintendo Switch"], image_url_h2x1_s: $picture}' > "$stores/nintendo/games/40.json"
    jq -n --arg pictures "$address/pictures/nintendo" '{fs_id: "30", title: "The Legend of Zelda: Ocarina of Time",
      system_names_txt: ["Wii", "Nintendo 64"], image_url_h16x9_s: "\($pictures)/time_image500w.png", image_url_sq_s: "\($pictures)/square.jpg"}' \
      > "$stores/nintendo/games/30.json"
    printf 'the small picture of the game' | tee "$stores/pictures/nintendo/kart_image500w.jpg" > "$stores/pictures/nintendo/time_image500w.png"
    printf 'the large picture of the game' > "$stores/pictures/nintendo/time_image1600w.png"
    jq -n '{tree: [
      {path: "Named_Boxarts/Legend of Zelda, The - Ocarina of Time (USA).png", mode: "100644"},
      {path: "Named_Logos", mode: "040000"},
      {path: "Named_Logos/Legend of Zelda, The - Majora\u0027s Mask (USA).png", mode: "100644"},
      {path: "Named_Logos/Legend of Zelda, The - Ocarina of Time (Europe).png", mode: "100644"},
      {path: "Named_Logos/Legend of Zelda, The - Ocarina of Time (USA) (GameCube).png", mode: "120000"},
      {path: "Named_Logos/Legend of Zelda, The - Ocarina of Time (USA) (Rev 1).png", mode: "100644"},
      {path: "Named_Logos/Legend of Zelda, The - Ocarina of Time (USA).png", mode: "100644"}
    ]}' > "$stores/thumbnails/n64/names.json"
    printf 'the logo of the game' > "$stores/thumbnails/n64/Named_Logos/Legend of Zelda, The - Ocarina of Time (USA).png"

    # The store of PlayStation has the things that come with a game too, and
    # more than one picture for a place of the home screen.
    playstation "antichamber" "downloadable_game|UP1-ANTI_00-DELUXE|Antichamber Deluxe Edition" "add_on|UP1-ANTI_00-HAT|Antichamber" \
      "downloadable_game|UP1-ANTI_00-OLD|Antichamber™|2013-01-31T00:00:00Z" "downloadable_game|UP1-ANTI_00-GAME|Antichamber™|2024-05-01T00:00:00Z"
    playstation "pong" "add_on|UP1-PONG_00-HAT|pong"
    product UP1-ANTI_00-GAME "Antichamber™" "product|VIDEO|PREVIEW|preview.mp4" "product|IMAGE|MASTER|master.png" \
      "product|IMAGE|EDITION_KEY_ART|key.jpg" "product|IMAGE|LOGO|logo.png" "concept|IMAGE|BACKGROUND_LAYER_ART|layer.png" \
      "concept|IMAGE|GAMEHUB_COVER_ART|art.jpg" "concept|IMAGE|LOGO|other.png"
    for picture in master.png key.jpg logo.png layer.png art.jpg other.png; do
      printf '%s' "the picture $picture" > "$stores/pictures/playstation/$picture"
    done

    # GOG has the address of a cover with a place for the name of a size.
    jq -n '{products: [{id: 56, title: "Celeste Classic 2"}, {id: 54, title: "Celeste", releaseDate: "2008.01.25"},
      {id: 55, title: "Celeste", releaseDate: "2018.01.25"}]}' > "$stores/gog/search/celeste.json"
    jq -n '{products: [{id: 57, title: "ZETA"}]}' > "$stores/gog/search/zeta.json"
    for game in 55 57; do
      jq -n --arg pictures "$address/pictures/gog" '{
        _links: {logo: {href: "\($pictures)/logo.png"}, backgroundImage: {href: "\($pictures)/background.jpg"}, galaxyBackgroundImage: {href: "\($pictures)/galaxy.jpg"}},
        _embedded: {product: {title: "A game of GOG", _links: {image: {href: "\($pictures)/cover_{formatter}.png"}}}}
      }' > "$stores/gog/games/$game"
    done
    for picture in logo.png background.jpg galaxy.jpg cover_800.png; do
      printf '%s' "the picture $picture" > "$stores/pictures/gog/$picture"
    done

    # The input of the caller stays with the caller.
    python3 ${gameLibrary} sync <<< 'input that is not for the hosts'

    expect '[.columns[] | [.id, .kind]] == [
      ["games", "games"], ["desk-0", "host"], ["box-0", "host"], ["off-0", "host"], ["dark-0", "host"],
      ["switch", "system"], ["ps2", "system"], ["programs", "programs"]
    ]'

    expect 'column("games").items | map({id, title, command, directory, mangohud}) == [
      {id: "games/pong", title: "pong", command: ["${shell}", "\($ENV.root)/games/pong/start.sh"], directory: "\($ENV.root)/games/pong", mangohud: true},
      {id: "games/Tux Racer", title: "Tux Racer", command: ["${shell}", "\($ENV.root)/games/Tux Racer/start.sh"], directory: "\($ENV.root)/games/Tux Racer", mangohud: true},
      {id: "games/悪魔城 🦇", title: "悪魔城 🦇", command: ["${shell}", "\($ENV.root)/games/悪魔城 🦇/start.sh"], directory: "\($ENV.root)/games/悪魔城 🦇", mangohud: true}
    ]'
    expect '[.columns[] | select(.id != "games") | .items[] | select(has("mangohud"))] == []'

    expect 'column("switch").items | map({title, command}) == [
      {title: "Mario Kart", command: ["/bin/eden", "-f", "-g", "\($ENV.root)/roms/switch/Mario Kart.xci"]},
      {title: "Ocarina of Time (USA)", command: ["/bin/eden", "-f", "-g", "\($ENV.root)/roms/switch/Ocarina of Time (USA).xci"]},
      {title: "Zelda", command: ["/bin/eden", "-f", "-g", "\($ENV.root)/roms/switch/Zelda.NSP"]}
    ]'
    test -d "$TMPDIR/roms/ps2"
    expect 'column("ps2").items == []'

    expect 'column("programs").items | map({title, command, icon, controls}) == [
      {title: "Browser", command: ["/bin/browser"], icon: "public", controls: "desktop"},
      {title: "ARMSX2", command: ["/bin/armsx2"], icon: null, controls: null},
      {title: "Eden", command: ["/bin/eden", "-f"], icon: null, controls: null}
    ]'

    expect 'titles("desk-0") == ["Desktop", "alpha", "Beta", "Zeta"]'
    # The library tells which entries are games: the home screen keeps the
    # games that the user played last, and not the other entries.
    expect 'column("desk-0").items | map(.game) == [null, true, true, true]'
    expect '[column("games", "switch").items[].game] | length == 6 and all'
    expect 'column("programs").items | map(.game) == [null, null, null]'
    expect 'titles("box-0") == ["Antichamber", "Celeste"]'
    expect 'titles("off-0") == ["Desktop"]'
    expect 'titles("dark-0") == []'
    expect '[.columns[] | select(.kind == "host") | .id as $host | .items[]
      | .command == ["${stream}", "start", $host, .title]
        and .release == ["${stream}", "stop", $host]
        and .host == $host
        and .hud == (if .title == "Desktop" then null else ["${stream}", "share", $host] end)
        and (.window | type == "string" and length > 0)
    ] | length == 7 and all'

    # Every game has the pictures of its game in a store: a game of this
    # device, a game of a system and a game of a host. Two games with one app
    # have the same pictures. A store gets the question for a title when the
    # stores before it did not give a picture of each kind, and it gives only
    # the kinds that are not there. A program and the desktop of a host are
    # not games.
    expect_matches 'found == {
      "Antichamber": {steam: null, nintendo: null, playstation: "UP1-ANTI_00-GAME"},
      "Beta": {steam: null, nintendo: "61", playstation: null, gog: null},
      "Celeste": {steam: "10", nintendo: null, playstation: null, gog: "55"},
      "Mario Kart": {steam: null, nintendo: "40", playstation: null, gog: null},
      "Ocarina of Time (USA)": {steam: null, nintendo: "30"},
      "Tux Racer": {steam: "7"},
      "Zelda": {steam: null, nintendo: "70", playstation: null, gog: null},
      "Zeta": {steam: null, nintendo: null, playstation: null, gog: "57"},
      "alpha": {steam: null, nintendo: null, playstation: null, gog: null},
      "pong": {steam: "9", nintendo: null, playstation: null, gog: null},
      "悪魔城 🦇": {steam: "7"}
    } and .chosen == {} and .refused == {}'
    expect 'column("games").items | map({art, hero, logo}) == [
      {art: app(9; "cover.jpg"), hero: null, logo: app(9; "logo.png")},
      {art: app(7; "cover.jpg"), hero: app(7; "hero.jpg"), logo: app(7; "logo.png")},
      {art: app(7; "cover.jpg"), hero: app(7; "hero.jpg"), logo: app(7; "logo.png")}
    ]'
    expect 'game("box-0/Celeste") == {art: app(10; "cover.jpg"), hero: kept("gog"; 55; "hero.jpg"), logo: app(10; "logo.png")}'
    expect 'game("switch/Mario Kart") == {art: kept("nintendo"; 40; "cover.jpg"), hero: null, logo: null}'
    expect 'game("switch/Ocarina of Time (USA)")
      == {art: kept("nintendo"; 30; "cover.png"), hero: kept("nintendo"; 30; "hero.png"), logo: kept("nintendo"; 30; "logo.png")}'
    expect 'game("box-0/Antichamber") == {art: kept("playstation"; "UP1-ANTI_00-GAME"; "cover.jpg"),
      hero: kept("playstation"; "UP1-ANTI_00-GAME"; "hero.jpg"), logo: kept("playstation"; "UP1-ANTI_00-GAME"; "logo.png")}'
    expect 'game("desk-0/Zeta") == {art: kept("gog"; 57; "cover.png"), hero: kept("gog"; 57; "hero.jpg"), logo: kept("gog"; 57; "logo.png")}'
    expect '[.columns[].items[] | select(.art or .hero or .logo)] | length == 8'
    test "$(cat "$pictures/steam/7/cover.jpg")" = 'the picture of the app'
    test "$(cat "$pictures/steam/7/hero.jpg")" = 'the wide picture of the app'
    # The logo has no clear edges, and a logo without alpha has none to cut.
    python3 ${logo} check "$pictures/steam/7/logo.png" 6
    python3 ${logo} check "$pictures/steam/9/logo.png" 4
    cmp "$pictures/steam/10/logo.png" "$stores/pictures/steam/10/logo.png"
    test "$(cat "$pictures/nintendo/30/cover.png")" = 'the small picture of the game'
    test "$(cat "$pictures/nintendo/30/hero.png")" = 'the large picture of the game'
    test "$(cat "$pictures/nintendo/30/logo.png")" = 'the logo of the game'
    # A cover has the name of the game in it, and a wide picture does not.
    # The store gives each of them in the size that the home screen shows.
    test "$(cat "$pictures/playstation/UP1-ANTI_00-GAME/cover.jpg")" = 'the picture key.jpg'
    test "$(cat "$pictures/playstation/UP1-ANTI_00-GAME/hero.jpg")" = 'the picture art.jpg'
    test "$(cat "$pictures/playstation/UP1-ANTI_00-GAME/logo.png")" = 'the picture logo.png'
    test "$(requests 'key.jpg?w=920')" = 1
    test "$(requests 'art.jpg?w=1920')" = 1
    test "$(cat "$pictures/gog/57/cover.png")" = 'the picture cover_800.png'
    test "$(cat "$pictures/gog/57/hero.jpg")" = 'the picture galaxy.jpg'
    test "$(cat "$pictures/gog/57/logo.png")" = 'the picture logo.png'
    test "$(find "$pictures/gog/55" -type f -printf '%f')" = hero.jpg
    # One request gives the pictures of all the games of a store.
    test "$(requests /steam/search)" = 11
    test "$(requests /steam/items)" = 1
    test "$(requests /steam/servers)" = 1
    test "$(requests /steam/cmsocket/)" = 1
    test "$(requests /nintendo/search)" = 9
    test "$(requests /nintendo/games)" = 1
    test "$(requests /thumbnails/n64/names.json)" = 1
    test "$(requests /playstation/search/)" = 8
    test "$(requests /playstation/product)" = 1
    test "$(requests /gog/search)" = 7
    test "$(requests /gog/games)" = 2
    test "$(requests 'desktop')" = 0

    # A store gets one question for a title, also for a title that it does not have.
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

    # A picture that the user gave a game is above the picture from a store.
    # A game of a host has its pictures in a folder with its title, which is
    # not a game of this device.
    touch "$games/Tux Racer/cover.png"
    mkdir "$switch/hero" "$games/Doom"
    touch "$switch/hero/Zelda.jpg" "$games/Doom/logo.png"
    python3 ${gameLibrary} sync
    expect 'game("games/Tux Racer") == {art: "\($ENV.root)/games/Tux Racer/cover.png", hero: app(7; "hero.jpg"), logo: app(7; "logo.png")}'
    expect 'game("switch/Zelda") == {art: null, hero: "\($ENV.root)/roms/switch/hero/Zelda.jpg", logo: null}'
    expect 'game("off-0/Doom") == {art: null, hero: null, logo: "\($ENV.root)/games/Doom/logo.png"}'
    expect 'titles("games") == ["pong", "Tux Racer", "悪魔城 🦇"]'

    # The user chooses the game of a store for a title, also for a game of a
    # host, and that a store or all the stores do not have a game. An id
    # without a store is the id of a Steam app. The choice is above the
    # answer of the search.
    python3 ${gameLibrary} art "Zelda" 7
    python3 ${gameLibrary} art "Doom" steam:9
    python3 ${gameLibrary} art "Tux Racer" none
    python3 ${gameLibrary} art "Mario Kart" nintendo:none
    python3 ${gameLibrary} art "alpha" playstation:UP1-ANTI_00-GAME
    expect_matches '.chosen == {
      "Doom": {steam: "9"}, "Mario Kart": {nintendo: null},
      "Tux Racer": {steam: null, nintendo: null, playstation: null, gog: null},
      "Zelda": {steam: "7"}, "alpha": {playstation: "UP1-ANTI_00-GAME"}
    } and found["Tux Racer"] == {steam: "7"} and found["Mario Kart"].nintendo == "40"'
    expect 'game("switch/Zelda") == {art: app(7; "cover.jpg"), hero: "\($ENV.root)/roms/switch/hero/Zelda.jpg", logo: app(7; "logo.png")}'
    expect 'game("off-0/Doom") == {art: app(9; "cover.jpg"), hero: null, logo: "\($ENV.root)/games/Doom/logo.png"}'
    expect 'game("games/Tux Racer") == {art: "\($ENV.root)/games/Tux Racer/cover.png", hero: null, logo: null}'
    expect 'game("games/悪魔城 🦇") == {art: app(7; "cover.jpg"), hero: app(7; "hero.jpg"), logo: app(7; "logo.png")}'
    expect 'game("switch/Mario Kart") == {art: null, hero: null, logo: null}'
    expect 'game("desk-0/alpha") == game("box-0/Antichamber")'

    # The choice of a game gets its pictures again. A sync gets only the
    # pictures that are not there. While Steam does not tell the logos of its
    # apps, a logo comes from its usual address, and Steam did not refuse a
    # request for pictures.
    printf 'the new picture of the app' > "$stores/pictures/steam/9/header.jpg"
    python3 ${gameLibrary} sync
    test "$(cat "$pictures/steam/9/cover.jpg")" = 'the picture of the app'
    echo /steam/servers > "$stores/refusing"
    python3 ${gameLibrary} art "pong" 9
    rm "$stores/refusing"
    test "$(cat "$pictures/steam/9/cover.jpg")" = 'the new picture of the app'
    python3 ${logo} check "$pictures/steam/9/logo.png" 4
    expect_matches '.refused == {}'

    # A game that is not in the library, a game that the store does not have, a
    # title in place of the id, a store that is not one and the id of another
    # store change nothing.
    cp "$matches" "$TMPDIR/matches.json"
    if python3 ${gameLibrary} art "Quake" 7; then exit 1; fi
    if python3 ${gameLibrary} art "pong" 8; then exit 1; fi
    if python3 ${gameLibrary} art "pong" playstation:UP1-PONG_00-GAME; then exit 1; fi
    if python3 ${gameLibrary} art "pong" gog:56; then exit 1; fi
    if python3 ${gameLibrary} art "pong" "Tux Racer"; then exit 1; fi
    if python3 ${gameLibrary} art "pong" xbox:9; then exit 1; fi
    if python3 ${gameLibrary} art "pong" nintendo:UP1-ANTI_00-GAME; then exit 1; fi
    cmp "$matches" "$TMPDIR/matches.json"
    test ! -e "$pictures/steam/8"
    test ! -e "$pictures/playstation/UP1-PONG_00-GAME"

    # While a store gives no answer, the library has the new games without
    # pictures, and the sync stops at the first question. A game whose pictures
    # did not all come has none of them. The next sync gets what is not there.
    # A new app has its pictures at addresses that only Steam tells: the
    # logo in the info of the app, in two sizes, in one or not at all.
    mkdir -p "$games/Newer" "$games/Newest" "$stores/pictures/steam/14/2f6a" "$stores/pictures/steam/15/9a0b"
    printf '"appinfo" { "appid" "14" "common" { "name" "Newer" "library_assets_full" { "library_hero" { "image" { "english" "library_hero.jpg" } } } } }' \
      > "$stores/steam/info/14"
    printf '"appinfo"\n{\n\t"common"\n\t{\n\t\t"name"\t\t"The \\"Newest\\""\n\t\t"library_assets_full" { "library_logo" { "image" { "english" "9a0b/logo.png" } "image2x" { "english" "9a0b/logo_2x.png" } } }\n\t}\n}\n' \
      > "$stores/steam/info/15"
    printf 'the logo of the new app' > "$stores/pictures/steam/15/9a0b/logo_2x.png"
    touch "$games/Newer/start.sh" "$games/Newest/start.sh"
    found "newer" "app|14|Newer"
    found "newest" "app|15|Newest"
    app 14 header=2f6a/header.jpg library_hero_2x=2f6a/library_hero_2x.jpg library_hero=library_hero.jpg
    app 15 header=header.jpg
    printf 'the picture of the app' | tee "$stores/pictures/steam/14/2f6a/header.jpg" > "$stores/pictures/steam/15/header.jpg"
    printf 'the wide picture of the app' > "$stores/pictures/steam/14/2f6a/library_hero_2x.jpg"
    echo /steam/ > "$stores/down"
    asked=$(requests /)
    python3 ${gameLibrary} sync
    test "$(requests /)" = "$((asked + 1))"
    expect 'game("games/Newer") == {art: null, hero: null, logo: null}'
    expect_matches '(.found | has("Newer") or has("Newest") | not) and .refused == {}'

    echo /2f6a/library_hero > "$stores/down"
    python3 ${gameLibrary} sync
    expect_matches 'found.Newer == {steam: "14"} and found.Newest == {steam: "15"}'
    test ! -e "$pictures/steam/14"
    test ! -e "$pictures/steam/15"
    expect 'game("games/Newer") == {art: null, hero: null, logo: null}'

    # A game without a picture of a kind at a store gets it from the next
    # store that has the game.
    playstation "newer" "downloadable_game|UP1-NEWER_00-GAME|Newer"
    product UP1-NEWER_00-GAME "Newer" "product|IMAGE|LOGO|logo.png"
    rm "$stores/down"
    python3 ${gameLibrary} sync
    expect 'game("games/Newer") == {art: app(14; "cover.jpg"), hero: app(14; "hero.jpg"), logo: kept("playstation"; "UP1-NEWER_00-GAME"; "logo.png")}'
    expect 'game("games/Newest") == {art: app(15; "cover.jpg"), hero: null, logo: app(15; "logo.png")}'
    test "$(cat "$pictures/steam/15/logo.png")" = 'the logo of the new app'
    test "$(requests '/steam/15/9a0b/logo_2x.png')" = 1
    test "$(requests '/steam/15/logo')" = 0
    test "$(requests '/steam/14/logo')" = 0
    expect_matches 'found.Newer == {steam: "14", nintendo: null, playstation: "UP1-NEWER_00-GAME"}'
    test "$(find "$pictures/playstation/UP1-NEWER_00-GAME" -type f -printf '%f')" = logo.png
    test -z "$(find "$pictures" -mindepth 1 -maxdepth 1 -name '.*')"

    # A product that the store finds and then does not have gives no
    # pictures, and it gets no more requests.
    mkdir "$games/Older"
    touch "$games/Older/start.sh"
    playstation "older" "downloadable_game|UP1-OLDER_00-GAME|Older"
    python3 ${gameLibrary} sync
    expect_matches 'found.Older == {steam: null, nintendo: null, playstation: "UP1-OLDER_00-GAME", gog: null}'
    expect 'game("games/Older") == {art: null, hero: null, logo: null}'
    asked=$(requests /)
    python3 ${gameLibrary} sync
    test "$(requests /)" = "$asked"

    # A store that refuses a request gets no request for some time, also not
    # for a choice of the user. The stores after it wait for its answer.
    mkdir "$games/Later"
    touch "$games/Later/start.sh"
    echo /steam/search > "$stores/refusing"
    asked=$(requests /)
    python3 ${gameLibrary} sync
    test "$(requests /)" = "$((asked + 1))"
    expect_matches '(.refused | keys == ["steam"]) and (.found | has("Later") | not)'
    rm "$stores/refusing"
    python3 ${gameLibrary} sync
    if python3 ${gameLibrary} art "pong" 9; then exit 1; fi
    test "$(requests /)" = "$((asked + 1))"
    change_matches '.refused.steam -= 15 * 60'
    python3 ${gameLibrary} sync
    expect_matches 'found.Later == {steam: null, nintendo: null, playstation: null, gog: null}'
    test "$(requests /)" = "$((asked + 5))"

    # A store gets new games, so after some time it gets the question again
    # for a title that it did not have.
    change_matches '.found.Later.steam.day -= 29'
    python3 ${gameLibrary} sync
    test "$(requests /)" = "$((asked + 5))"
    change_matches '.found.Later.steam.day -= 1'
    python3 ${gameLibrary} sync
    test "$(requests /)" = "$((asked + 6))"
    test "$(requests 'term=later')" = 3

    # A sync asks the stores about a number of new games, at a pace. The
    # other games wait for the next sync.
    mkdir "$games/First" "$games/Second"
    touch "$games/First/start.sh" "$games/Second/start.sh"
    substitute "$GAME_LIBRARY_CONFIG" "$TMPDIR/slow.json" --replace-fail '"budget":50' '"budget":1' --replace-fail '"pace":0' '"pace":0.5'
    asked=$(requests /)
    start=$(date +%s%N)
    GAME_LIBRARY_CONFIG="$TMPDIR/slow.json" python3 ${gameLibrary} sync
    test "$(( ($(date +%s%N) - start) / 1000000 ))" -ge 1500
    test "$(requests /)" = "$((asked + 4))"
    expect_matches '.found | has("First") and (has("Second") | not)'
    GAME_LIBRARY_CONFIG="$TMPDIR/slow.json" python3 ${gameLibrary} sync
    test "$(requests /)" = "$((asked + 8))"
    expect_matches '.found | has("Second")'

    # Without the stores, the library has the games. A store that gives no
    # answer did not refuse a request. A title has its place in the list by
    # its name without the article at its start.
    kill "$server"
    wait "$server" || true
    mkdir "$games/Last" "$games/The Middle"
    touch "$games/Last/start.sh" "$games/The Middle/start.sh"
    cp "$matches" "$TMPDIR/matches.json"
    python3 ${gameLibrary} sync
    cmp "$matches" "$TMPDIR/matches.json"
    expect 'column("games").items | map(.title)
      == ["First", "Last", "Later", "The Middle", "Newer", "Newest", "Older", "pong", "Second", "Tux Racer", "悪魔城 🦇"]'
    expect 'game("games/Newer") == {art: app(14; "cover.jpg"), hero: app(14; "hero.jpg"), logo: kept("playstation"; "UP1-NEWER_00-GAME"; "logo.png")}'

    # The games that the user chose do not go when their file is damaged: the sync stops.
    cp "$library" "$TMPDIR/previous.json"
    echo '{"chosen": {"pong": {"steam": "nine"}}, "found": {}, "refused": {}}' > "$matches"
    if python3 ${gameLibrary} sync; then exit 1; fi
    cmp "$library" "$TMPDIR/previous.json"

    touch "$out"
  ''
