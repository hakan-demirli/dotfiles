#!/usr/bin/env python3

import argparse
import asyncio
import base64
import fcntl
import gzip
import hashlib
import http.client
import json
import math
import os
import re
import shutil
import socket
import ssl
import struct
import sys
import tempfile
import time
import unicodedata
import urllib.error
import urllib.request
import zlib
from collections.abc import Callable, Iterable, Iterator
from contextlib import closing, contextmanager
from dataclasses import dataclass, fields, replace
from enum import IntEnum
from http import HTTPStatus
from pathlib import Path, PurePosixPath
from typing import Any
from urllib.parse import quote, urlsplit

PROGRAM = "game-library"
DESKTOP = "Desktop"
START = "start.sh"
COVER = "cover"
HERO = "hero"
LOGO = "logo"
# The word that the user gives in place of the id of a game, for a game that a store does not have.
NO_GAME = "none"
# A name can be with or without them: Baldur's Gate and Baldurs Gate are one name.
APOSTROPHES = "'\u2019"
# A name can have a number in Roman digits: Final Fantasy X is Final Fantasy 10.
ROMAN = {
    "ii": "2",
    "iii": "3",
    "iv": "4",
    "v": "5",
    "vi": "6",
    "vii": "7",
    "viii": "8",
    "ix": "9",
    "x": "10",
    "xi": "11",
    "xii": "12",
    "xiii": "13",
    "xiv": "14",
    "xv": "15",
    "xvi": "16",
}
# The words of a name that tell an edition of a game, and not another game.
EDITION = frozenset(
    {
        "4k",
        "anniversary",
        "classic",
        "complete",
        "cut",
        "definitive",
        "deluxe",
        "digital",
        "directors",
        "edition",
        "enhanced",
        "final",
        "game",
        "gold",
        "goty",
        "hd",
        "legacy",
        "legendary",
        "of",
        "premium",
        "remaster",
        "remastered",
        "special",
        "standard",
        "the",
        "uhd",
        "ultimate",
        "year",
    }
)
# The words of a name that tell a thing that comes with a game, and not the game.
EXTRAS = frozenset({"artbook", "demo", "dlc", "ost", "playtest", "soundtrack"})
# The parts of a title that tell the region or the version of a file: (USA), [v1.2].
TAGS = re.compile(r"\([^)]*\)|\[[^\]]*\]")
# A name of first letters with dots: S.T.A.L.K.E.R.
INITIALS = re.compile(r"\b(?:[^\W\d_]\.){2,}")
# The signs between a name and its subtitle.
PARTS = re.compile(r":|\s[-\u2013\u2014]\s|[\u2013\u2014/]")
# The maker of a game at the start of its name: Marvel's Spider-Man.
MAKER = re.compile(r"(?:\w+\s){0,2}\w+['\u2019]s\s")
# The article of a name, where a list of names has it after the name: Legend of Zelda, The.
ARTICLE = re.compile(r", The\b")
# The store of Nintendo gives a picture in its small size. The large one has
# the same address with the other size in it.
NINTENDO_SMALL = "image500w"
NINTENDO_LARGE = "image1600w"
# The thumbnails of a system: the folder of its logos, the mode of a file
# that is only a link to another one, and the regions of a game, the first
# choice first.
THUMBNAIL_LOGOS = "Named_Logos/"
THUMBNAIL_LINK = "120000"
THUMBNAIL_REGIONS = ("(USA", "(World", "(Europe")
# The pictures of a product of the PlayStation store, by their roles there:
# the first role that the product has gives the picture. A cover shows the
# name of the game, and a wide picture does not.
PLAYSTATION_COVERS = (
    "SIXTEEN_BY_NINE_BANNER",
    "EDITION_KEY_ART",
    "FOUR_BY_THREE_BANNER",
    "MASTER",
)
PLAYSTATION_HEROES = ("GAMEHUB_COVER_ART", "BACKGROUND", "BACKGROUND_LAYER_ART")
PLAYSTATION_LOGOS = ("LOGO",)
# The widths at which the PlayStation store gives a cover and a wide picture.
PLAYSTATION_COVER_WIDTH = 920
PLAYSTATION_HERO_WIDTH = 1920
# The protocol of the Steam client, for the info of an app: the sign of a
# message in the form of Protocol Buffers, the kinds of the messages, the
# version of the protocol, the system that the client tells, the user without
# an account and the result of a logon that Steam accepts.
STEAM_PROTOBUF = 0x80000000
STEAM_MULTI = 1
STEAM_LOGOFF = 706
STEAM_LOGGED_ON = 751
STEAM_LOGON = 5514
STEAM_INFO_REQUEST = 8903
STEAM_INFO = 8904
STEAM_HELLO = 9805
STEAM_PROTOCOL = 65580
STEAM_LINUX = (1 << 32) - 203
STEAM_ANONYMOUS = (1 << 56) | (10 << 52)
STEAM_OK = 1
# Steam sends other messages between its answers. A talk with more messages
# than this is not one that this program knows.
STEAM_MESSAGES = 64
# The kinds of the frames of a web socket, and the text that a server joins
# to the key of a client to show that it speaks the protocol.
WEB_SOCKET_BINARY = 2
WEB_SOCKET_CLOSE = 8
WEB_SOCKET_PING = 9
WEB_SOCKET_PONG = 10
WEB_SOCKET_SIGN = "258EAFA5-E914-47DA-95CA-C5AB0DC85B11"
# The size at which GOG gives a cover, by its name there, and the wide
# pictures of a game of GOG: the first one that the game has gives the picture.
GOG_COVER = "800"
GOG_HEROES = ("galaxyBackgroundImage", "backgroundImage")
# A store that refused a request gets no request for this time.
REST_SECONDS = 15 * 60
# A store gets new games. So it gets the question for a title that it did
# not have again after this time.
ASK_AGAIN_DAYS = 30
SECONDS_OF_DAY = 24 * 60 * 60
STREAM_WINDOW = " - Moonlight$"
ART_EXTENSIONS = ("png", "jpg", "jpeg", "webp")
PNG_SIGNATURE = b"\x89PNG\r\n\x1a\n"
# The chunks that tell how to read the colours of a PNG. They stay with the picture.
PNG_COLOUR_CHUNKS = (b"sRGB", b"gAMA", b"cHRM", b"iCCP")
# The colour types of a PNG that have alpha as their last channel, and the number of their channels.
PNG_CHANNELS = {4: 2, 6: 4}
# A pixel with this alpha or less is clear: the faint shadow around a logo is not the logo.
CLEAR_ALPHA = 24
CONNECT_TIMEOUT_SECONDS = 4
QUERY_TIMEOUT_SECONDS = 10
FETCH_TIMEOUT_SECONDS = 20


class LibraryError(RuntimeError):
    pass


class Missing(LibraryError):
    # The address answers that it has nothing.
    pass


class Unreachable(LibraryError):
    # The address gives no answer now. It can give one at a later time.
    pass


class Failed(LibraryError):
    # The address refuses the request, or its answer does not have the form
    # that this program knows. The same request would get the same answer.
    pass


class Resting(LibraryError):
    # The store refused a request a short time before now.
    pass


class UnknownPicture(ValueError):
    pass


@dataclass(frozen=True)
class System:
    id: str
    title: str
    directory: Path
    extensions: frozenset[str]
    emulator: tuple[str, ...]


@dataclass(frozen=True)
class Program:
    title: str
    command: tuple[str, ...]
    # The name of its symbol, and the profile that the gamepad has in it.
    icon: str | None
    controls: str | None


@dataclass(frozen=True)
class Host:
    id: str
    address: str
    desktop: bool


@dataclass(frozen=True)
class Place:
    # The place of a picture of a game: a picture with this name in this directory.
    directory: Path
    name: str


@dataclass(frozen=True)
class Pictures:
    # The places of the pictures of a game, by their names in the library: its
    # cover, its wide picture for the whole screen and its logo.
    art: Place
    hero: Place
    logo: Place


KINDS = frozenset(field.name for field in fields(Pictures))


@dataclass(frozen=True)
class Game:
    # A game of the library. A store can have its pictures. A game can also
    # have pictures of its own, which the user gave it. A game of an emulated
    # system has the name of that system.
    title: str
    fields: dict[str, Any]
    own: Pictures | None
    system: str | None = None


@dataclass(frozen=True)
class Shortcut:
    # An entry of the library that is not a game: a program, or the desktop of a host.
    title: str
    fields: dict[str, Any]


@dataclass(frozen=True)
class Column:
    id: str
    title: str
    kind: str
    entries: tuple[Game | Shortcut, ...]


@dataclass(frozen=True)
class Named:
    # A game of a store, by its id there, with the name that the store gives
    # it. Some stores tell the day of its release and its systems too.
    id: str
    name: str
    released: str = ""
    systems: tuple[str, ...] = ()


class Fit(IntEnum):
    # How the name of a game of a store fits a title. A lower fit is the better one.
    # The name is the title.
    SAME = 0
    # The name is the title and the words of an edition: Okami is Okami HD.
    EDITION = 1
    # A word of the title is the first letters of words of the name: GTA V is Grand Theft Auto V.
    SHORT = 2
    # The name is the title and a subtitle: Sekiro is Sekiro: Shadows Die Twice.
    SUBTITLE = 3
    # The title is the subtitle of the name: Skyrim is The Elder Scrolls V: Skyrim.
    WITHIN = 4


@dataclass(frozen=True)
class Found:
    # The answer of a store to the search for a title, and the day of the
    # answer: its game for the title, or no game for a title that it does not have.
    game: str | None
    day: int


@dataclass(frozen=True)
class Matches:
    # The game of each store for a title. The user chose some of them, and the
    # searches found the others. A store that refused a request has the time
    # of that here.
    chosen: dict[str, dict[str, str | None]]
    found: dict[str, dict[str, Found]]
    refused: dict[str, int]

    def asked(self, title: str, store: str, day: int) -> bool:
        if store in self.chosen.get(title, {}):
            return True
        found = self.found.get(title, {}).get(store)
        return found is not None and (
            found.game is not None or day - found.day < ASK_AGAIN_DAYS
        )

    def game(self, title: str, store: str) -> str | None:
        # The choice of the user is above the answer of the search.
        chosen = self.chosen.get(title, {})
        if store in chosen:
            return chosen[store]
        found = self.found.get(title, {}).get(store)
        return None if found is None else found.game


@dataclass(frozen=True)
class Picture:
    extension: str
    data: bytes


@dataclass(frozen=True)
class Offer:
    # The addresses of the pictures of a game of a store. A store can have a
    # picture in more than one size or place: the first address that has a
    # picture gives it.
    name: str
    cover: tuple[str, ...]
    hero: tuple[str, ...]
    logo: tuple[str, ...]


@dataclass(frozen=True)
class Art:
    # The pictures of a game of a store. A store can be without a picture of a kind.
    name: str
    cover: Picture | None
    hero: Picture | None
    logo: Picture | None


@dataclass(frozen=True)
class Png:
    # A PNG with alpha. A row holds the channels of its pixels, one byte for each.
    width: int
    colour_type: int
    colour_chunks: tuple[tuple[bytes, bytes], ...]
    rows: tuple[bytes, ...]


@dataclass(frozen=True)
class Box:
    left: int
    top: int
    right: int
    bottom: int


@dataclass(frozen=True)
class Steam:
    search: str
    items: str
    picture: str
    servers: str
    socket: str
    logo: tuple[str, ...]


@dataclass(frozen=True)
class Nintendo:
    search: str
    games: str
    # The repository of the thumbnails of a system, by the name that the store gives the system.
    thumbnails: dict[str, str]
    names: str
    logo: str


@dataclass(frozen=True)
class PlayStation:
    search: str
    product: str
    headers: dict[str, str]


@dataclass(frozen=True)
class Gog:
    search: str
    game: str


@dataclass(frozen=True)
class Config:
    library: Path
    games: Path
    shell: str
    stream: str
    steam: Steam
    nintendo: Nintendo
    playstation: PlayStation
    gog: Gog
    pace: float
    budget: int
    pictures: Path
    matches: Path
    systems: tuple[System, ...]
    programs: tuple[Program, ...]
    hosts: tuple[Host, ...]


def log(message: str) -> None:
    print(f"{PROGRAM}: {message}", file=sys.stderr, flush=True)


def load_config(path: str) -> Config:
    try:
        raw = json.loads(Path(path).read_text())
        return Config(
            library=Path(raw["library"]),
            games=Path(raw["games"]),
            shell=str(raw["shell"]),
            stream=str(raw["stream"]),
            steam=Steam(
                search=str(raw["steam"]["search"]),
                items=str(raw["steam"]["items"]),
                picture=str(raw["steam"]["picture"]),
                servers=str(raw["steam"]["servers"]),
                socket=str(raw["steam"]["socket"]),
                logo=tuple(str(url) for url in raw["steam"]["logo"]),
            ),
            nintendo=Nintendo(
                search=str(raw["nintendo"]["search"]),
                games=str(raw["nintendo"]["games"]),
                thumbnails={
                    str(system): str(repository)
                    for system, repository in raw["nintendo"]["thumbnails"].items()
                },
                names=str(raw["nintendo"]["names"]),
                logo=str(raw["nintendo"]["logo"]),
            ),
            playstation=PlayStation(
                search=str(raw["playstation"]["search"]),
                product=str(raw["playstation"]["product"]),
                headers={
                    str(name): str(value)
                    for name, value in raw["playstation"]["headers"].items()
                },
            ),
            gog=Gog(
                search=str(raw["gog"]["search"]),
                game=str(raw["gog"]["game"]),
            ),
            pace=float(raw["pace"]),
            budget=int(raw["budget"]),
            pictures=Path(raw["pictures"]),
            matches=Path(raw["matches"]),
            systems=tuple(
                System(
                    id=str(system["id"]),
                    title=str(system["title"]),
                    directory=Path(system["directory"]),
                    extensions=frozenset(
                        str(extension).lower() for extension in system["extensions"]
                    ),
                    emulator=tuple(str(word) for word in system["emulator"]),
                )
                for system in raw["systems"]
            ),
            programs=tuple(
                Program(
                    title=str(program["title"]),
                    command=tuple(str(word) for word in program["command"]),
                    icon=program.get("icon"),
                    controls=program.get("controls"),
                )
                for program in raw["programs"]
            ),
            hosts=tuple(
                Host(
                    id=str(host["id"]),
                    address=str(host["address"]),
                    desktop=bool(host["desktop"]),
                )
                for host in raw["hosts"]
            ),
        )
    except (OSError, ValueError, KeyError, TypeError, AttributeError) as e:
        raise LibraryError(f"cannot read {path}: {e}") from e


def picture_file(place: Place) -> Path | None:
    for extension in ART_EXTENSIONS:
        picture = place.directory / f"{place.name}.{extension}"
        if picture.is_file():
            return picture
    return None


def art(sources: list[Pictures]) -> dict[str, str]:
    # The first source that has a picture of a kind gives that picture.
    def first(places: Iterable[Place]) -> Path | None:
        files = (picture_file(place) for place in places)
        return next((file for file in files if file is not None), None)

    files = {
        "art": first(source.art for source in sources),
        "hero": first(source.hero for source in sources),
        "logo": first(source.logo for source in sources),
    }
    return {name: str(file) for name, file in files.items() if file is not None}


def order(title: str) -> tuple[str, str]:
    # The place of a title in a list is by its name without the article at
    # its start: The Witcher is with the titles that start with W.
    return title.casefold().removeprefix("the "), title


def game_directories(config: Config) -> list[Path]:
    # A game is a directory of the games folder that holds start.sh. The name
    # of the directory is the title of the game.
    if not config.games.is_dir():
        return []
    return [
        directory
        for directory in sorted(
            config.games.iterdir(), key=lambda path: order(path.name)
        )
        if (directory / START).is_file()
    ]


def game_pictures(directory: Path) -> Pictures:
    # The pictures of one game in a folder of its own: next to a game of this
    # device, or in the folder of a game of a store.
    return Pictures(
        art=Place(directory, COVER),
        hero=Place(directory, HERO),
        logo=Place(directory, LOGO),
    )


def local_games(config: Config) -> list[Game]:
    return [
        Game(
            title=directory.name,
            fields={
                "detail": "On this device",
                "command": [config.shell, str(directory / START)],
                "directory": str(directory),
                # A PC game starts through MangoHud, which limits its frames
                # and draws its overlay. An emulator does both itself.
                "mangohud": True,
            },
            own=game_pictures(directory),
        )
        for directory in game_directories(config)
    ]


def rom_files(system: System) -> list[Path]:
    if not system.directory.is_dir():
        return []
    return [
        path
        for path in sorted(
            system.directory.iterdir(), key=lambda path: (order(path.stem), path.name)
        )
        if path.is_file() and path.suffix.lower().removeprefix(".") in system.extensions
    ]


def rom_pictures(path: Path) -> Pictures:
    # A game of a system is one file, so its cover has the name of the file.
    # Its other pictures have that name too, each in a directory of its kind.
    # A directory is not a game, so no picture there is the cover of a game.
    return Pictures(
        art=Place(path.parent, path.stem),
        hero=Place(path.parent / HERO, path.stem),
        logo=Place(path.parent / LOGO, path.stem),
    )


def roms(system: System) -> list[Game]:
    return [
        Game(
            title=path.stem,
            fields={
                "detail": system.title,
                "command": [*system.emulator, str(path)],
            },
            own=rom_pictures(path),
            system=system.title,
        )
        for path in rom_files(system)
    ]


class Web:
    # The way to the stores. A request waits for its turn, so that the stores
    # do not get the requests faster than the pace.
    def __init__(self, pace: float) -> None:
        self.pace = pace
        self.turn = 0.0

    def pause(self) -> None:
        time.sleep(max(0.0, self.turn - time.monotonic()))
        self.turn = time.monotonic() + self.pace

    def get(self, url: str, headers: dict[str, str] | None = None) -> bytes:
        self.pause()
        try:
            request = urllib.request.Request(url, headers=headers or {})
            with urllib.request.urlopen(
                request, timeout=FETCH_TIMEOUT_SECONDS
            ) as response:
                return response.read()
        except urllib.error.HTTPError as e:
            if e.code == HTTPStatus.NOT_FOUND:
                raise Missing(f"{url} is not there") from e
            # An address that refuses to answer has too much work, or a limit of requests.
            raise Failed(f"cannot get {url}: {e}") from e
        except (OSError, http.client.HTTPException) as e:
            raise Unreachable(f"cannot get {url}: {e}") from e
        except ValueError as e:
            raise LibraryError(f"cannot get {url}: {e}") from e


@contextmanager
def reading(store: str, subject: str) -> Iterator[None]:
    try:
        yield
    except (
        ValueError,
        LookupError,
        TypeError,
        AttributeError,
        EOFError,
        struct.error,
        zlib.error,
    ) as e:
        raise Failed(f"{store} gave an unknown answer for {subject}") from e


class Socket:
    # A web socket to a server: a connection that carries whole messages in
    # both directions.
    def __init__(self, url: str) -> None:
        address = urlsplit(url)
        secure = address.scheme == "wss"
        host = address.hostname or ""
        self.link = socket.create_connection(
            (host, address.port or (443 if secure else 80)),
            timeout=FETCH_TIMEOUT_SECONDS,
        )
        self.unread = b""
        try:
            if secure:
                self.link = ssl.create_default_context().wrap_socket(
                    self.link, server_hostname=host
                )
            key = base64.b64encode(os.urandom(16)).decode()
            self.link.sendall(
                (
                    f"GET {address.path} HTTP/1.1\r\nHost: {address.netloc}\r\n"
                    "Upgrade: websocket\r\nConnection: Upgrade\r\n"
                    f"Sec-WebSocket-Key: {key}\r\nSec-WebSocket-Version: 13\r\n\r\n"
                ).encode()
            )
            while b"\r\n\r\n" not in self.unread:
                self.unread += self.more()
            head, self.unread = self.unread.split(b"\r\n\r\n", 1)
            status, *lines = head.decode("latin-1").split("\r\n")
            headers = {
                name.strip().lower(): value.strip()
                for name, _, value in (line.partition(":") for line in lines)
            }
            sign = hashlib.sha1(
                (key + WEB_SOCKET_SIGN).encode(), usedforsecurity=False
            ).digest()
            if (
                status.split()[1:2] != ["101"]
                or headers.get("sec-websocket-accept")
                != base64.b64encode(sign).decode()
            ):
                raise ConnectionError(f"{url} is not a web socket: {status}")
        except BaseException:
            self.link.close()
            raise

    def more(self) -> bytes:
        data = self.link.recv(65536)
        if not data:
            raise ConnectionError("the server closed the connection")
        return data

    def take(self, count: int) -> bytes:
        while len(self.unread) < count:
            self.unread += self.more()
        taken, self.unread = self.unread[:count], self.unread[count:]
        return taken

    def send(self, payload: bytes, kind: int = WEB_SOCKET_BINARY) -> None:
        # The protocol wants that a client hides the bytes of a message with
        # four random bytes.
        if len(payload) < 126:
            size = bytes([0x80 | len(payload)])
        elif len(payload) < 0x10000:
            size = bytes([0x80 | 126]) + struct.pack(">H", len(payload))
        else:
            size = bytes([0x80 | 127]) + struct.pack(">Q", len(payload))
        mask = os.urandom(4)
        hidden = bytes(byte ^ mask[place % 4] for place, byte in enumerate(payload))
        self.link.sendall(bytes([0x80 | kind]) + size + mask + hidden)

    def receive(self) -> bytes:
        # A message can come in parts, and the server can ask between them if
        # the client is there.
        message = b""
        while True:
            first, second = self.take(2)
            length = second & 0x7F
            if length == 126:
                (length,) = struct.unpack(">H", self.take(2))
            elif length == 127:
                (length,) = struct.unpack(">Q", self.take(8))
            payload = self.take(length)
            kind = first & 0x0F
            if kind == WEB_SOCKET_CLOSE:
                raise ConnectionError("the server closed the connection")
            if kind == WEB_SOCKET_PING:
                self.send(payload, WEB_SOCKET_PONG)
            elif kind != WEB_SOCKET_PONG:
                message += payload
                if first & 0x80:
                    return message

    def close(self) -> None:
        self.link.close()


def png_chunks(data: bytes) -> Iterator[tuple[bytes, bytes]]:
    if not data.startswith(PNG_SIGNATURE):
        raise UnknownPicture("it is not a PNG")
    offset = len(PNG_SIGNATURE)
    while offset + 8 <= len(data):
        (length,) = struct.unpack_from(">I", data, offset)
        yield data[offset + 4 : offset + 8], data[offset + 8 : offset + 8 + length]
        offset += 12 + length


def restore(kind: int, row: bytearray, above: bytes, step: int) -> None:
    # A PNG holds a byte of a row as its difference to the bytes of the pixel at
    # its left and of the row above it. The kind of the row tells to which.
    if kind == 1:
        for i in range(step, len(row)):
            row[i] = (row[i] + row[i - step]) & 255
    elif kind == 2:
        for i in range(len(row)):
            row[i] = (row[i] + above[i]) & 255
    elif kind == 3:
        for i in range(len(row)):
            left = row[i - step] if i >= step else 0
            row[i] = (row[i] + (left + above[i]) // 2) & 255
    elif kind == 4:
        for i in range(len(row)):
            left = row[i - step] if i >= step else 0
            corner = above[i - step] if i >= step else 0
            guess = left + above[i] - corner
            to_left = abs(guess - left)
            to_above = abs(guess - above[i])
            to_corner = abs(guess - corner)
            if to_left <= to_above and to_left <= to_corner:
                row[i] = (row[i] + left) & 255
            elif to_above <= to_corner:
                row[i] = (row[i] + above[i]) & 255
            else:
                row[i] = (row[i] + corner) & 255
    elif kind != 0:
        raise UnknownPicture(f"it has rows of the unknown kind {kind}")


def read_png(data: bytes) -> Png:
    header = None
    colour_chunks = []
    packed = []
    for kind, body in png_chunks(data):
        if kind == b"IHDR":
            header = body
        elif kind == b"IDAT":
            packed.append(body)
        elif kind in PNG_COLOUR_CHUNKS:
            colour_chunks.append((kind, body))
    try:
        width, height, depth, colour_type, _, _, interlace = struct.unpack(
            ">IIBBBBB", header or b""
        )
        rows_data = zlib.decompress(b"".join(packed))
    except (struct.error, zlib.error) as e:
        raise UnknownPicture(f"it is damaged: {e}") from e
    if depth != 8 or colour_type not in PNG_CHANNELS or interlace != 0:
        raise UnknownPicture(
            f"it has depth {depth}, colour type {colour_type} and interlace {interlace}"
        )
    step = PNG_CHANNELS[colour_type]
    stride = width * step
    if len(rows_data) != height * (stride + 1):
        raise UnknownPicture("it does not have the size that it gives")
    rows: list[bytes] = []
    above = bytes(stride)
    for y in range(height):
        start = y * (stride + 1)
        row = bytearray(rows_data[start + 1 : start + 1 + stride])
        restore(rows_data[start], row, above, step)
        above = bytes(row)
        rows.append(above)
    return Png(width, colour_type, tuple(colour_chunks), tuple(rows))


def write_png(png: Png) -> bytes:
    def chunk(kind: bytes, body: bytes) -> bytes:
        return (
            struct.pack(">I", len(body))
            + kind
            + body
            + struct.pack(">I", zlib.crc32(kind + body))
        )

    header = struct.pack(
        ">IIBBBBB", png.width, len(png.rows), 8, png.colour_type, 0, 0, 0
    )
    # Each row is there as it is, which is the row kind 0.
    rows_data = b"".join(b"\0" + row for row in png.rows)
    return b"".join(
        [
            PNG_SIGNATURE,
            chunk(b"IHDR", header),
            *(chunk(kind, body) for kind, body in png.colour_chunks),
            chunk(b"IDAT", zlib.compress(rows_data, 9)),
            chunk(b"IEND", b""),
        ]
    )


def solid_box(png: Png) -> Box | None:
    # The part of the picture between its first and last rows and columns that are not clear.
    step = PNG_CHANNELS[png.colour_type]
    clear = bytes(0 if alpha <= CLEAR_ALPHA else 1 for alpha in range(256))
    alphas = [row[step - 1 :: step].translate(clear) for row in png.rows]
    solid = [y for y, alpha in enumerate(alphas) if any(alpha)]
    if not solid:
        return None
    return Box(
        left=min(png.width - len(alphas[y].lstrip(b"\0")) for y in solid),
        top=solid[0],
        right=max(len(alphas[y].rstrip(b"\0")) for y in solid),
        bottom=solid[-1] + 1,
    )


def cut(logo: Picture) -> Picture:
    # A store gives a logo in the middle of a clear picture, and the home screen
    # shows a picture as large as its place lets it. So the clear edges go. A
    # logo that this does not read keeps them.
    if logo.extension != "png":
        return logo
    try:
        png = read_png(logo.data)
    except UnknownPicture as e:
        log(f"the logo keeps its clear edges: {e}")
        return logo
    box = solid_box(png)
    if box is None:
        return logo
    step = PNG_CHANNELS[png.colour_type]
    rows = tuple(
        row[box.left * step : box.right * step]
        for row in png.rows[box.top : box.bottom]
    )
    return Picture(
        logo.extension,
        write_png(Png(box.right - box.left, png.colour_type, png.colour_chunks, rows)),
    )


def picture(web: Web, url: str) -> Picture:
    extension = PurePosixPath(urlsplit(url).path).suffix.lower().removeprefix(".")
    if extension not in ART_EXTENSIONS:
        raise Missing(f"{url} is not a picture of a type that the home screen shows")
    return Picture(extension, web.get(url))


def first_picture(web: Web, urls: tuple[str, ...]) -> Picture | None:
    for url in urls:
        try:
            return picture(web, url)
        except Missing:
            continue
    return None


def pictures(web: Web, offer: Offer, kinds: frozenset[str]) -> Art:
    # A store gives only the kinds of pictures that a game does not have.
    def wanted(kind: str, urls: tuple[str, ...]) -> Picture | None:
        return first_picture(web, urls) if kind in kinds else None

    logo = wanted("logo", offer.logo)
    return Art(
        name=offer.name,
        cover=wanted("art", offer.cover),
        hero=wanted("hero", offer.hero),
        logo=None if logo is None else cut(logo),
    )


def plain(name: str) -> tuple[str, ...]:
    # The words of a name without their case, their accents and their signs:
    # ELDEN RING and Elden Ring are one name, with or without a trademark sign.
    joined = INITIALS.sub(lambda initials: initials.group().replace(".", ""), name)
    letters = (
        letter
        for letter in unicodedata.normalize("NFD", joined.casefold())
        if letter not in APOSTROPHES and unicodedata.category(letter) != "Mn"
    )
    return tuple(
        "".join(letter if letter.isalnum() else " " for letter in letters).split()
    )


def words(name: str) -> tuple[str, ...]:
    return tuple(ROMAN.get(word, word) for word in plain(name))


def bare(name: tuple[str, ...]) -> tuple[str, ...]:
    # A name can be with or without the article at its start: The Witcher 3
    # and Witcher 3 are one name.
    return name[1:] if name[:1] == ("the",) else name


def parts(name: str) -> list[tuple[str, ...]]:
    # The words of a name and of each of its subtitles.
    return [part for part in map(words, PARTS.split(name)) if part]


def term(title: str) -> tuple[str, ...]:
    # The words of a title for the search of a store. A sign between the words
    # can hide the game: Steam finds nothing for a title with a dash in it.
    return plain(TAGS.sub(" ", title))


def covered(title: tuple[str, ...], name: tuple[str, ...]) -> tuple[int, bool] | None:
    # The number of the first words of a name that are the title, and if a
    # word of the title is there in its long form. A word of the title is the
    # same word of the name, or the first letters of the next words of the name.
    count = 0
    short = False
    for word in title:
        if name[count : count + 1] == (word,):
            count += 1
        elif (
            len(word) > 1
            and word.isalpha()
            and tuple(long[0] for long in name[count : count + len(word)])
            == tuple(word)
        ):
            count += len(word)
            short = True
        else:
            return None
    return count, short


def fit(title: tuple[str, ...], name: str) -> Fit | None:
    # A name with another word after the title is another game: Dark Souls is
    # not Dark Souls III, and Minecraft is not Minecraft Dungeons.
    if EXTRAS.intersection(words(name)):
        return None
    maker = MAKER.match(name)
    fits = []
    for text in (name, *([name[maker.end() :]] if maker else [])):
        whole = bare(words(text))
        cover = covered(title, whole)
        if cover is None:
            continue
        count, short = cover
        if EDITION.issuperset(whole[count:]):
            fits.append(
                Fit.SHORT if short else Fit.SAME if count == len(whole) else Fit.EDITION
            )
        elif not short and bare(parts(text)[0]) == title:
            fits.append(Fit.SUBTITLE)
    if fits:
        return min(fits)
    for part in map(bare, parts(name)[1:]):
        if part[: len(title)] == title and EDITION.issuperset(part[len(title) :]):
            return Fit.WITHIN
    return None


def released(day: Any) -> str:
    # The day of the release of a game as its digits, the year first: a later
    # day is a larger text. A game without a known day has no digits.
    digits = "".join(digit for digit in str(day or "") if digit.isdigit())
    return digits[:8] if len(digits) >= 8 else ""


def closest(
    title: str,
    games: list[Named],
    systems: frozenset[tuple[str, ...]] = frozenset(),
) -> Named | None:
    # A store answers with the games that are like the title, and not with the
    # game first: Hades II is before Hades. So the game is the one whose name
    # fits the title best. Two games can have one name: an old game and the
    # new game that was made from it. Then the game of an emulated system is
    # the one for that system. Without one, the game is the newest one, and of
    # two games of one day, the first in the answer.
    wanted = bare(words(TAGS.sub(" ", title)))
    fits = [(fit(wanted, game.name), game) for game in games] if wanted else []
    known = [(how, game) for how, game in fits if how is not None]
    if not known:
        return None
    best = min(how for how, _ in known)
    same = [game for how, game in known if how == best]
    own = [game for game in same if systems.intersection(map(words, game.systems))]
    return max(own or same, key=lambda game: game.released)


def steam_search(config: Config, web: Web, wanted: tuple[str, ...]) -> list[Named]:
    # Steam finds only the apps that have every word of the search, and a title
    # can end with a word that Steam does not know, as the short name of an
    # edition. So the last words go, one after the other, while Steam finds
    # nothing and four of each five words stay.
    least = max(1, -(-len(wanted) * 4 // 5))
    for count in range(len(wanted), least - 1, -1):
        asked = " ".join(wanted[:count])
        answer = web.get(config.steam.search.replace("{title}", quote(asked, safe="")))
        with reading("Steam", f"the search for {asked}"):
            apps = [
                Named(str(int(item["id"])), str(item["name"]))
                for item in json.loads(answer)["items"]
                if item["type"] == "app"
            ]
        if apps:
            return apps
    return []


def varint(number: int) -> bytes:
    # A number in the form of Protocol Buffers: seven bits in each byte, the
    # low bits first, and a sign on each byte that is not the last.
    out = bytearray()
    while True:
        low = number & 0x7F
        number >>= 7
        out.append(low | (0x80 if number else 0))
        if not number:
            return bytes(out)


def number_field(field: int, number: int) -> bytes:
    return varint(field << 3) + varint(number)


def fixed_field(field: int, number: int) -> bytes:
    return varint(field << 3 | 1) + struct.pack("<Q", number)


def bytes_field(field: int, data: bytes) -> bytes:
    return varint(field << 3 | 2) + varint(len(data)) + data


def read_varint(data: bytes, at: int) -> tuple[int, int]:
    number = 0
    shift = 0
    while True:
        byte = data[at]
        at += 1
        number |= (byte & 0x7F) << shift
        shift += 7
        if not byte & 0x80:
            return number, at


def message_fields(data: bytes) -> dict[int, list[Any]]:
    # The fields of a message in the form of Protocol Buffers, by their
    # numbers. A message can have a field more than one time.
    found: dict[int, list[Any]] = {}
    at = 0
    while at < len(data):
        key, at = read_varint(data, at)
        kind = key & 7
        value: int | bytes
        if kind == 0:
            value, at = read_varint(data, at)
        elif kind == 1:
            (value,) = struct.unpack_from("<Q", data, at)
            at += 8
        elif kind == 2:
            length, at = read_varint(data, at)
            value = data[at : at + length]
            at += length
        elif kind == 5:
            (value,) = struct.unpack_from("<I", data, at)
            at += 4
        else:
            raise ValueError(f"a field of the unknown kind {kind}")
        found.setdefault(key >> 3, []).append(value)
    return found


def steam_message(kind: int, header: bytes, body: bytes) -> bytes:
    return struct.pack("<II", kind | STEAM_PROTOBUF, len(header)) + header + body


def steam_messages(data: bytes) -> Iterator[tuple[int, dict[int, list[Any]], bytes]]:
    # The kind, the fields of the header and the body of each message that
    # Steam sent. Steam puts messages together into one, and it can pack them.
    kind, length = struct.unpack_from("<II", data)
    if not kind & STEAM_PROTOBUF:
        return
    body = data[8 + length :]
    if kind != STEAM_MULTI | STEAM_PROTOBUF:
        yield kind & ~STEAM_PROTOBUF, message_fields(data[8 : 8 + length]), body
        return
    multi = message_fields(body)
    together = multi[2][0]
    if multi.get(1, [0])[0]:
        together = gzip.decompress(together)
    at = 0
    while at < len(together):
        (size,) = struct.unpack_from("<I", together, at)
        yield from steam_messages(together[at + 4 : at + 4 + size])
        at += 4 + size


def key_values(text: str) -> dict[str, Any]:
    # The text form in which Steam gives values under keys: "key" "value", or
    # "key" { more keys }.
    words: list[tuple[bool, str]] = []
    at = 0
    while at < len(text):
        if text[at] == '"':
            word = []
            at += 1
            while text[at] != '"':
                if text[at] == "\\":
                    at += 1
                word.append(text[at])
                at += 1
            words.append((True, "".join(word)))
        elif text[at] in "{}":
            words.append((False, text[at]))
        at += 1

    def block(at: int) -> tuple[dict[str, Any], int]:
        values: dict[str, Any] = {}
        while at < len(words) and words[at][0]:
            key = words[at][1]
            if words[at + 1] == (False, "{"):
                values[key], at = block(at + 2)
            else:
                values[key] = words[at + 1][1]
                at += 2
        return values, at + 1

    return block(0)[0]


def steam_logos(
    config: Config, web: Web, apps: list[str]
) -> dict[str, tuple[str, ...]]:
    # The files of the logo of each app, the large one first, for the apps
    # that the info of Steam knows. The Steam client gets the info of an app
    # in this way: it connects to a server of Steam, it logs on as a user
    # without an account, and one request gives the info of all the apps.
    answer = web.get(config.steam.servers)
    with reading("Steam", "its servers"):
        endpoints = [
            str(server["endpoint"])
            for server in json.loads(answer)["response"]["serverlist"]
            if server["type"] == "websockets"
        ]
    if not endpoints:
        raise Failed("Steam has no server with a web socket")
    web.pause()
    logos: dict[str, tuple[str, ...]] = {}
    waiting = set(apps)
    end = time.monotonic() + FETCH_TIMEOUT_SECONDS
    try:
        with closing(
            Socket(config.steam.socket.replace("{endpoint}", endpoints[0]))
        ) as link:
            link.send(steam_message(STEAM_HELLO, b"", number_field(1, STEAM_PROTOCOL)))
            link.send(
                steam_message(
                    STEAM_LOGON,
                    fixed_field(1, STEAM_ANONYMOUS) + number_field(2, 0),
                    number_field(1, STEAM_PROTOCOL)
                    + bytes_field(6, b"english")
                    + number_field(7, STEAM_LINUX),
                )
            )
            session = b""
            for _ in range(STEAM_MESSAGES):
                if not waiting or time.monotonic() > end:
                    break
                with reading("Steam", "the info of its apps"):
                    for kind, header, body in steam_messages(link.receive()):
                        if kind == STEAM_LOGGED_ON:
                            result = message_fields(body).get(1, [0])[0]
                            if result != STEAM_OK:
                                raise Failed(
                                    f"Steam refused the user without an account, with the result {result}"
                                )
                            session = fixed_field(1, header[1][0]) + number_field(
                                2, header[2][0]
                            )
                            link.send(
                                steam_message(
                                    STEAM_INFO_REQUEST,
                                    session + fixed_field(10, 1),
                                    b"".join(
                                        bytes_field(2, number_field(1, int(app)))
                                        for app in apps
                                    ),
                                )
                            )
                        elif kind == STEAM_INFO:
                            info = message_fields(body)
                            for unknown in info.get(2, []):
                                waiting.discard(str(unknown))
                            for packed in info.get(1, []):
                                fields_of_app = message_fields(packed)
                                app = str(fields_of_app[1][0])
                                waiting.discard(app)
                                text = fields_of_app.get(5, [b""])[0]
                                root = key_values(text.rstrip(b"\0").decode())
                                if not root:
                                    continue
                                sizes = (
                                    next(iter(root.values()))
                                    .get("common", {})
                                    .get("library_assets_full", {})
                                    .get("library_logo", {})
                                )
                                files = (
                                    sizes.get(size, {}).get("english")
                                    for size in ("image2x", "image")
                                )
                                logos[app] = tuple(str(file) for file in files if file)
            if waiting:
                raise Failed("Steam did not give the info of its apps")
            link.send(steam_message(STEAM_LOGOFF, session, b""))
    except OSError as e:
        raise Unreachable(f"cannot ask Steam for the info of its apps: {e}") from e
    return logos


def steam_offers(config: Config, web: Web, apps: list[str]) -> dict[str, Offer]:
    # One request gives the pictures of all the apps. A new app has its
    # pictures at addresses that only this answer tells.
    def addresses(assets: dict[str, Any], files: Iterable[str]) -> tuple[str, ...]:
        form = str(assets["asset_url_format"])
        return tuple(
            config.steam.picture.replace("{path}", form.replace("${FILENAME}", file))
            for file in files
        )

    def named(assets: dict[str, Any], kinds: tuple[str, ...]) -> tuple[str, ...]:
        return addresses(
            assets, (str(assets[kind]) for kind in kinds if kind in assets)
        )

    request = {
        "ids": [{"appid": int(app)} for app in apps],
        "context": {"language": "english", "country_code": "US"},
        "data_request": {"include_assets": True},
    }
    answer = web.get(
        config.steam.items.replace(
            "{input}", quote(json.dumps(request, separators=(",", ":")), safe="")
        )
    )
    with reading("Steam", "the pictures of its apps"):
        items = {
            str(int(item["appid"])): (str(item["name"]), dict(item["assets"]))
            for item in json.loads(answer)["response"].get("store_items", [])
            if item["success"] == 1 and item.get("assets") is not None
        }
    # The answer does not tell the logo. The info of an app tells its files.
    # Without the info, an app has its logo at the usual addresses, in two
    # sizes, in one or not at all.
    try:
        logos = steam_logos(config, web, list(items)) if items else {}
    except (Missing, Unreachable, Failed) as e:
        log(
            f"Steam did not tell the logos of its apps, so each logo comes from its usual address: {e}"
        )
        logos = {}
    with reading("Steam", "the pictures of its apps"):
        return {
            app: Offer(
                name=name,
                cover=named(assets, ("header",)),
                hero=named(assets, ("library_hero_2x", "library_hero")),
                logo=addresses(assets, logos[app])
                if app in logos
                else tuple(url.replace("{id}", app) for url in config.steam.logo),
            )
            for app, (name, assets) in items.items()
        }


def nintendo_search(config: Config, web: Web, wanted: tuple[str, ...]) -> list[Named]:
    asked = " ".join(wanted)
    answer = web.get(config.nintendo.search.replace("{title}", quote(asked, safe="")))
    with reading("Nintendo", f"the search for {asked}"):
        return [
            Named(
                str(game["fs_id"]),
                str(game["title"]),
                released(game.get("date_from")),
                tuple(str(system) for system in game.get("system_names_txt", [])),
            )
            for game in json.loads(answer)["response"]["docs"]
        ]


def thumbnail_logos(config: Config, web: Web, repository: str) -> list[str]:
    answer = web.get(config.nintendo.names.replace("{system}", repository))
    with reading("The thumbnails", f"the logos of {repository}"):
        return [
            str(file["path"])
            for file in json.loads(answer)["tree"]
            if file["mode"] != THUMBNAIL_LINK
            and str(file["path"]).startswith(THUMBNAIL_LOGOS)
        ]


def nintendo_logo(
    config: Config,
    web: Web,
    name: str,
    systems: list[str],
    logos: dict[str, list[str]],
) -> tuple[str, ...]:
    # The store of Nintendo has no logos. The thumbnails of an old system have
    # the logo of a game under its name there, with the region of the game:
    # Legend of Zelda, The - Ocarina of Time (USA).
    def region(path: str) -> int:
        return next(
            (place for place, region in enumerate(THUMBNAIL_REGIONS) if region in path),
            len(THUMBNAIL_REGIONS),
        )

    wanted = bare(words(name))
    for system in systems:
        repository = config.nintendo.thumbnails.get(system)
        if repository is None:
            continue
        if repository not in logos:
            logos[repository] = thumbnail_logos(config, web, repository)
        same = [
            path
            for path in logos[repository]
            if bare(words(TAGS.sub(" ", ARTICLE.sub("", PurePosixPath(path).stem))))
            == wanted
        ]
        if same:
            first = min(same, key=lambda path: (region(path), len(path), path))
            return (
                config.nintendo.logo.replace("{system}", repository).replace(
                    "{path}", quote(first)
                ),
            )
    return ()


def nintendo_offers(config: Config, web: Web, ids: list[str]) -> dict[str, Offer]:
    # One request gives the pictures of all the games.
    answer = web.get(
        config.nintendo.games.replace(
            "{ids}", quote(" OR ".join(f'"{id}"' for id in ids), safe="")
        ).replace("{count}", str(len(ids)))
    )
    with reading("Nintendo", "the pictures of its games"):
        games = [
            (
                str(game["fs_id"]),
                str(game["title"]),
                [str(system) for system in game.get("system_names_txt", [])],
                [
                    str(game[shape])
                    for shape in ("image_url_h2x1_s", "image_url_h16x9_s")
                    if shape in game
                ],
                [str(game[shape]) for shape in ("image_url_sq_s",) if shape in game],
            )
            for game in json.loads(answer)["response"]["docs"]
        ]
    logos: dict[str, list[str]] = {}
    return {
        id: Offer(
            name=name,
            cover=(*wide, *square),
            hero=tuple(
                url.replace(NINTENDO_SMALL, NINTENDO_LARGE)
                for url in wide
                if NINTENDO_SMALL in url
            ),
            logo=nintendo_logo(config, web, name, systems, logos),
        )
        for id, name, systems, wide, square in games
    }


def playstation_search(
    config: Config, web: Web, wanted: tuple[str, ...]
) -> list[Named]:
    asked = " ".join(wanted)
    answer = web.get(
        config.playstation.search.replace("{title}", quote(asked, safe=""))
    )
    with reading("PlayStation", f"the search for {asked}"):
        return [
            Named(
                str(product["id"]),
                str(product["name"]),
                released(product.get("release_date")),
            )
            for product in json.loads(answer)["links"]
            # The store has the things that come with a game too.
            if product.get("top_category") == "downloadable_game"
        ]


def playstation_offers(config: Config, web: Web, ids: list[str]) -> dict[str, Offer]:
    def addresses(
        by_role: dict[str, str], roles: tuple[str, ...], width: int | None
    ) -> tuple[str, ...]:
        return tuple(
            by_role[role] if width is None else f"{by_role[role]}?w={width}"
            for role in roles
            if role in by_role
        )

    offers = {}
    for id in ids:
        answer = web.get(
            config.playstation.product.replace("{id}", id), config.playstation.headers
        )
        with reading("PlayStation", f"the product {id}"):
            product = json.loads(answer)["data"]["productRetrieve"]
            if product is None:
                continue
            by_role: dict[str, str] = {}
            for media in (
                *product["media"],
                *(product.get("concept") or {}).get("media", []),
            ):
                if media["type"] == "IMAGE":
                    by_role.setdefault(str(media["role"]), str(media["url"]))
            offers[id] = Offer(
                name=str(product["name"]),
                cover=addresses(by_role, PLAYSTATION_COVERS, PLAYSTATION_COVER_WIDTH),
                hero=addresses(by_role, PLAYSTATION_HEROES, PLAYSTATION_HERO_WIDTH),
                logo=addresses(by_role, PLAYSTATION_LOGOS, None),
            )
    return offers


def gog_search(config: Config, web: Web, wanted: tuple[str, ...]) -> list[Named]:
    asked = " ".join(wanted)
    answer = web.get(config.gog.search.replace("{title}", quote(asked, safe="")))
    with reading("GOG", f"the search for {asked}"):
        return [
            Named(
                str(game["id"]), str(game["title"]), released(game.get("releaseDate"))
            )
            for game in json.loads(answer)["products"]
        ]


def gog_offers(config: Config, web: Web, ids: list[str]) -> dict[str, Offer]:
    offers = {}
    for id in ids:
        try:
            answer = web.get(config.gog.game.replace("{id}", id))
        except Missing:
            continue
        with reading("GOG", f"the game {id}"):
            game = json.loads(answer)
            links = game["_links"]
            product = game["_embedded"]["product"]
            offers[id] = Offer(
                name=str(product["title"]),
                # The address of the cover has a place for the name of a size.
                cover=tuple(
                    str(product["_links"][kind]["href"]).replace(
                        "{formatter}", GOG_COVER
                    )
                    for kind in ("image",)
                    if kind in product["_links"]
                ),
                hero=tuple(
                    str(links[kind]["href"]) for kind in GOG_HEROES if kind in links
                ),
                logo=tuple(
                    str(links[kind]["href"]) for kind in ("logo",) if kind in links
                ),
            )
    return offers


@dataclass(frozen=True)
class Store:
    # A place that has pictures of games. It finds the games that are like the
    # words of a title, and it gives the addresses of the pictures of its games.
    id: str
    title: str
    ids: re.Pattern[str]
    search: Callable[[Config, Web, tuple[str, ...]], list[Named]]
    offers: Callable[[Config, Web, list[str]], dict[str, Offer]]


# A store gives the pictures of a kind that the stores before it do not have.
STORES = {
    store.id: store
    for store in (
        Store("steam", "Steam", re.compile("[1-9][0-9]*"), steam_search, steam_offers),
        Store(
            "nintendo",
            "Nintendo",
            re.compile("[0-9]+"),
            nintendo_search,
            nintendo_offers,
        ),
        Store(
            "playstation",
            "PlayStation",
            re.compile("[A-Za-z0-9_-]+"),
            playstation_search,
            playstation_offers,
        ),
        Store("gog", "GOG", re.compile("[0-9]+"), gog_search, gog_offers),
    )
}


@contextmanager
def locked(config: Config) -> Iterator[None]:
    # Two runs can change the same files at the same time: the sync of the
    # session and a command of the user. One of them waits here for the other.
    config.matches.parent.mkdir(parents=True, exist_ok=True)
    directory = os.open(config.matches.parent, os.O_RDONLY)
    try:
        fcntl.flock(directory, fcntl.LOCK_EX)
        yield
    finally:
        os.close(directory)


def today() -> int:
    return int(time.time()) // SECONDS_OF_DAY


def read_matches(config: Config) -> Matches:
    def game(store: str, raw: Any) -> str | None:
        if raw is None or (type(raw) is str and STORES[store].ids.fullmatch(raw)):
            return raw
        raise ValueError(f"{raw} is not the id of a game of {store}")

    def number(raw: Any) -> int:
        if type(raw) is not int:
            raise ValueError(f"{raw} is not a number")
        return raw

    try:
        text = config.matches.read_text()
    except FileNotFoundError:
        return Matches(chosen={}, found={}, refused={})
    try:
        raw = json.loads(text)
        return Matches(
            chosen={
                str(title): {store: game(store, id) for store, id in games.items()}
                for title, games in raw["chosen"].items()
            },
            found={
                str(title): {
                    store: Found(game(store, found["game"]), number(found["day"]))
                    for store, found in games.items()
                }
                for title, games in raw["found"].items()
            },
            refused={
                STORES[store].id: number(moment)
                for store, moment in raw["refused"].items()
            },
        )
    except (ValueError, KeyError, TypeError, AttributeError) as e:
        raise LibraryError(f"cannot read {config.matches}: {e}") from e


def write_matches(config: Config, matches: Matches) -> None:
    write(
        config.matches,
        {
            "chosen": {
                title: dict(sorted(games.items()))
                for title, games in sorted(matches.chosen.items())
            },
            "found": {
                title: {
                    store: {"game": found.game, "day": found.day}
                    for store, found in sorted(games.items())
                }
                for title, games in sorted(matches.found.items())
            },
            "refused": dict(sorted(matches.refused.items())),
        },
    )


def remember(config: Config, change: Callable[[Matches], Matches]) -> None:
    with locked(config):
        write_matches(config, change(read_matches(config)))


def remember_found(config: Config, title: str, store: Store, game: str | None) -> None:
    remember(
        config,
        lambda matches: replace(
            matches,
            found={
                **matches.found,
                title: {
                    **matches.found.get(title, {}),
                    store.id: Found(game, today()),
                },
            },
        ),
    )


def remember_chosen(config: Config, title: str, games: dict[str, str | None]) -> None:
    remember(
        config,
        lambda matches: replace(
            matches,
            chosen={
                **matches.chosen,
                title: {**matches.chosen.get(title, {}), **games},
            },
        ),
    )


def remember_refused(config: Config, store: Store) -> None:
    remember(
        config,
        lambda matches: replace(
            matches, refused={**matches.refused, store.id: int(time.time())}
        ),
    )


@contextmanager
def asking(config: Config, store: Store) -> Iterator[None]:
    # A store that refused a request has a limit of requests, or it changed.
    # More requests make that worse, so it gets none for some time.
    rest = read_matches(config).refused.get(store.id, 0) + REST_SECONDS - time.time()
    if rest > 0:
        raise Resting(
            f"{store.title} refused a request, so it gets no request for {math.ceil(rest / 60)} minutes"
        )
    try:
        yield
    except Failed:
        remember_refused(config, store)
        raise


def folder(config: Config, store: Store, game: str) -> Path:
    return config.pictures / store.id / quote(game, safe="")


def keep(config: Config, store: Store, game: str, art: Art) -> None:
    # The folder of a game is there when all the pictures that it gives are
    # there. So the pictures go into another folder first, which then becomes
    # the folder of the game. A game without pictures has an empty folder.
    kept = folder(config, store, game)
    kept.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=config.pictures, prefix=".") as temporary:
        fresh = Path(temporary) / kept.name
        fresh.mkdir()
        for name, picture in (
            (COVER, art.cover),
            (HERO, art.hero),
            (LOGO, art.logo),
        ):
            if picture is not None:
                (fresh / f"{name}.{picture.extension}").write_bytes(picture.data)
        with locked(config):
            shutil.rmtree(kept, ignore_errors=True)
            os.replace(fresh, kept)


def announce(store: Store, title: str, art: Art, kinds: frozenset[str]) -> None:
    log(f"{title} has pictures of {art.name} from {store.title}")
    for kind, name, picture in (
        ("art", "cover", art.cover),
        ("hero", "wide picture", art.hero),
        ("logo", "logo", art.logo),
    ):
        if kind in kinds and picture is None:
            log(f"{store.title} has no {name} of {art.name}")


def stream(config: Config, host: Host, title: str) -> dict[str, Any]:
    fields = {
        "detail": f"Streams from {host.id}",
        # A host has one game open, which can stay open without its stream.
        "host": host.id,
        "command": [config.stream, "start", host.id, title],
        # The host stops when the stream ended, but not when the stream was lost
        # or when the user left it.
        "release": [config.stream, "stop", host.id],
        "window": STREAM_WINDOW,
        "reports": True,
    }
    if title != DESKTOP:
        # The game runs on the host, so MangoHud limits its frames and draws
        # its overlay there. This command gives the host the settings and the
        # refresh rate of the panel.
        fields["hud"] = [config.stream, "share", host.id]
    return fields


def launched(program: Program) -> dict[str, Any]:
    fields: dict[str, Any] = {"detail": "App", "command": list(program.command)}
    if program.icon:
        fields["icon"] = program.icon
    if program.controls:
        fields["controls"] = program.controls
    return fields


def titled(config: Config, title: str) -> Pictures | None:
    # The games of a host are not on this device. A folder with the title of
    # one of them, in the folder of the games, holds the pictures that the
    # user gives it. A title that cannot be the name of a folder has none.
    if "/" in title or title in (".", ".."):
        return None
    return game_pictures(config.games / title)


def streamed(config: Config, host: Host, titles: list[str]) -> list[Game | Shortcut]:
    return [
        Shortcut(title, stream(config, host, title))
        if title == DESKTOP
        else Game(title, stream(config, host, title), own=titled(config, title))
        for title in titles
    ]


def playable(title: str) -> bool:
    return bool(title) and title != DESKTOP and "\n" not in title


async def query(host: Host) -> list[str] | None:
    process = await asyncio.create_subprocess_exec(
        "ssh",
        "-o",
        "BatchMode=yes",
        "-o",
        f"ConnectTimeout={CONNECT_TIMEOUT_SECONDS}",
        host.address,
        "rd-games.sh",
        # The input of the caller is not for the host.
        stdin=asyncio.subprocess.DEVNULL,
        stdout=asyncio.subprocess.PIPE,
        stderr=asyncio.subprocess.PIPE,
    )
    try:
        output, error = await asyncio.wait_for(
            process.communicate(), QUERY_TIMEOUT_SECONDS
        )
    except TimeoutError:
        process.kill()
        await process.wait()
        log(f"{host.id} did not list its games in time")
        return None
    if process.returncode != 0:
        log(
            f"cannot list the games of {host.id}: {error.decode(errors='replace').strip()}"
        )
        return None
    try:
        titles = json.loads(output)
    except ValueError:
        titles = None
    if not isinstance(titles, list) or not all(
        isinstance(title, str) for title in titles
    ):
        log(f"{host.id} listed its games in an unknown format")
        return None
    return [title for title in titles if playable(title)]


def previous_titles(config: Config) -> dict[str, list[str]]:
    # The titles of every column of the library that the home screen shows now.
    try:
        raw = json.loads(config.library.read_text())
        return {
            str(entry["id"]): [str(item["title"]) for item in entry["items"]]
            for entry in raw["columns"]
        }
    except (OSError, ValueError, KeyError, TypeError):
        return {}


async def listed(config: Config) -> list[Column]:
    listings = await asyncio.gather(*(query(host) for host in config.hosts))
    previous = previous_titles(config)
    columns = [Column("games", "Games", "games", tuple(local_games(config)))]
    for host, games in zip(config.hosts, listings, strict=True):
        if games is None and host.id in previous:
            # The host keeps the games it listed last, so they stay while it is offline.
            titles = previous[host.id]
        else:
            titles = ([DESKTOP] if host.desktop else []) + sorted(
                games or [], key=order
            )
        columns.append(
            Column(host.id, host.id, "host", tuple(streamed(config, host, titles)))
        )
    for system in config.systems:
        # The folder of a system is the place to put its games, so it is there before them.
        system.directory.mkdir(parents=True, exist_ok=True)
        columns.append(Column(system.id, system.title, "system", tuple(roms(system))))
    columns.append(
        Column(
            "programs",
            "Apps",
            "programs",
            tuple(
                Shortcut(program.title, launched(program))
                for program in config.programs
            ),
        )
    )
    return columns


def game_titles(columns: list[Column]) -> list[str]:
    titles = {
        entry.title
        for column in columns
        for entry in column.entries
        if isinstance(entry, Game)
    }
    return sorted(titles, key=lambda title: (title.lower(), title))


def shown(config: Config, game: Game, matches: Matches) -> dict[str, str]:
    # The pictures that the user gave a game are above the pictures from the
    # stores, and the pictures from a store are above those from the stores after it.
    games = ((store, matches.game(game.title, store.id)) for store in STORES.values())
    return art(
        ([] if game.own is None else [game.own])
        + [
            game_pictures(folder(config, store, id))
            for store, id in games
            if id is not None
        ]
    )


def library(config: Config, columns: list[Column], matches: Matches) -> dict[str, Any]:
    # The id of a game names it in the library, for the settings that a game keeps.
    return {
        "columns": [
            {
                "id": column.id,
                "title": column.title,
                "kind": column.kind,
                "items": [
                    {
                        "id": f"{column.id}/{entry.title}",
                        "title": entry.title,
                        **entry.fields,
                        # The home screen keeps the games that the user played
                        # last, and not the other entries.
                        **(
                            {"game": True, **shown(config, entry, matches)}
                            if isinstance(entry, Game)
                            else {}
                        ),
                    }
                    for entry in column.entries
                ],
            }
            for column in columns
        ]
    }


def write(path: Path, content: dict[str, Any]) -> bool:
    text = json.dumps(content, indent=2) + "\n"
    try:
        if path.read_text() == text:
            return False
    except OSError:
        pass
    path.parent.mkdir(parents=True, exist_ok=True)
    temporary = path.with_name(f".{path.name}.{os.getpid()}.tmp")
    try:
        temporary.write_text(text)
        os.replace(temporary, path)
    finally:
        temporary.unlink(missing_ok=True)
    return True


def publish(config: Config, columns: list[Column]) -> None:
    with locked(config):
        if write(config.library, library(config, columns, read_matches(config))):
            log("the library changed")


class Budget:
    # The titles that a sync asks the stores about. A sync with many new games
    # asks about some of them, and each next sync asks about more.
    def __init__(self, limit: int) -> None:
        self.limit = limit
        self.titles: set[str] = set()
        self.waiting: set[str] = set()

    def has(self, title: str) -> bool:
        if title not in self.titles and len(self.titles) >= self.limit:
            self.waiting.add(title)
            return False
        self.titles.add(title)
        return True


def settled(
    config: Config, matches: Matches, title: str, store: Store, day: int
) -> bool:
    # A store is done with a title when it gave its answer, and the pictures
    # of its game are here.
    if not matches.asked(title, store.id, day):
        return False
    game = matches.game(title, store.id)
    return game is None or folder(config, store, game).is_dir()


def illustrate(
    config: Config, web: Web, store: Store, columns: list[Column], budget: Budget
) -> None:
    # Gets from one store the kinds of pictures that the games do not have,
    # after the stores before it gave theirs. A title asks a store one time
    # for its game, and the answer stays: also the answer that the store does
    # not have the game.
    games: dict[str, list[Game]] = {}
    for column in columns:
        for entry in column.entries:
            if isinstance(entry, Game):
                games.setdefault(entry.title, []).append(entry)
    before = list(STORES.values())[: list(STORES).index(store.id)]
    day = today()

    def wanting() -> tuple[Matches, dict[str, frozenset[str]]]:
        # The titles that this store can help, each with the kinds of
        # pictures that a game with the title does not have.
        matches = read_matches(config)
        kinds = {
            title: frozenset(
                kind
                for game in games[title]
                for kind in KINDS - shown(config, game, matches).keys()
            )
            for title in game_titles(columns)
            if all(settled(config, matches, title, other, day) for other in before)
        }
        return matches, {title: lacking for title, lacking in kinds.items() if lacking}

    matches, titles = wanting()
    for title in titles:
        if matches.asked(title, store.id, day) or not budget.has(title):
            continue
        wanted = term(title)
        systems = frozenset(
            words(game.system) for game in games[title] if game.system is not None
        )
        found = closest(
            title, store.search(config, web, wanted) if wanted else [], systems
        )
        remember_found(config, title, store, None if found is None else found.id)
        if found is None:
            log(f"{store.title} has no game with the title {title}")
        else:
            log(f"{title} is {found.name} at {store.title}, the game {found.id}")
    # The pictures of a game are here when another title has that game too.
    publish(config, columns)

    matches, titles = wanting()
    missing: dict[str, tuple[str, frozenset[str]]] = {}
    for title, kinds in titles.items():
        game = matches.game(title, store.id)
        if (
            game is not None
            and not folder(config, store, game).is_dir()
            and budget.has(title)
        ):
            first, others = missing.get(game, (title, frozenset()))
            missing[game] = (first, others | kinds)
    if not missing:
        return
    # The library has the pictures of a game from the moment that they are
    # there, so the home screen shows them while the other games get theirs.
    offers = store.offers(config, web, list(missing))
    for game, (title, kinds) in missing.items():
        offer = offers.get(game)
        if offer is None:
            log(f"{store.title} has no game {game}, so it has no pictures for {title}")
            keep(config, store, game, Art(title, None, None, None))
            continue
        got = pictures(web, offer, kinds)
        keep(config, store, game, got)
        announce(store, title, got, kinds)
        publish(config, columns)


def fill(config: Config, web: Web, columns: list[Column]) -> None:
    budget = Budget(config.budget)
    for store in STORES.values():
        try:
            with asking(config, store):
                illustrate(config, web, store, columns, budget)
        except Resting as e:
            log(str(e))
        except Failed as e:
            log(f"{store.title} gets no request for {REST_SECONDS // 60} minutes: {e}")
        except Unreachable as e:
            # Without the network, each of the other stores waits as long for no answer.
            log(
                f"{store.title} does not answer, so the other pictures come with the next sync: {e}"
            )
            return
    if budget.waiting:
        log(
            f"a sync asks the stores about {budget.limit} new games, so the other games get their pictures with the next syncs"
        )


@dataclass(frozen=True)
class Chosen:
    # The choice of the user for a title: this game of a store.
    store: Store
    game: str


@dataclass(frozen=True)
class NoGame:
    # The choice of the user for a title: these stores do not have the game.
    stores: tuple[Store, ...]


def choice(text: str) -> Chosen | NoGame:
    name, _, game = text.rpartition(":")
    if not name and game == NO_GAME:
        return NoGame(tuple(STORES.values()))
    store = STORES.get(name) if name else next(iter(STORES.values()))
    if store is None:
        raise argparse.ArgumentTypeError(f"{name} is not one of {', '.join(STORES)}")
    if game == NO_GAME:
        return NoGame((store,))
    if not store.ids.fullmatch(game):
        raise argparse.ArgumentTypeError(
            f"{game} is not the id of a game of {store.title}"
        )
    return Chosen(store, game)


def parse_arguments(argv: list[str] | None) -> argparse.Namespace:
    parser = argparse.ArgumentParser(
        prog=PROGRAM,
        description="List the games of this device and of the streaming hosts for the home screen.",
    )
    commands = parser.add_subparsers(dest="command", required=True)
    commands.add_parser("sync", help="write the library of the home screen")
    cover = commands.add_parser(
        "art", help="choose the game of a store that gives the pictures of a game"
    )
    cover.add_argument("title", help="the title of the game on the home screen")
    cover.add_argument(
        "game",
        type=choice,
        metavar="GAME",
        help=(
            f"the id of the game on Steam, STORE:ID for a game of one of {', '.join(STORES)}, "
            f"STORE:{NO_GAME} for a game that the store does not have, "
            f"or {NO_GAME} for a game that no store has"
        ),
    )
    return parser.parse_args(argv)


def main(argv: list[str] | None = None) -> int:
    arguments = parse_arguments(argv)
    try:
        path = os.environ.get("GAME_LIBRARY_CONFIG")
        if not path:
            raise LibraryError("GAME_LIBRARY_CONFIG is not set")
        config = load_config(path)
        match arguments.command:
            case "sync":
                columns = asyncio.run(listed(config))
                # The home screen has the games before the stores give their pictures.
                publish(config, columns)
                fill(config, Web(config.pace), columns)
            case "art":
                columns = asyncio.run(listed(config))
                if arguments.title not in game_titles(columns):
                    raise LibraryError(
                        f"{arguments.title} is not a game of the library"
                    )
                match arguments.game:
                    case NoGame(stores):
                        remember_chosen(
                            config,
                            arguments.title,
                            {store.id: None for store in stores},
                        )
                        for store in stores:
                            log(f"{arguments.title} has no pictures from {store.title}")
                    case Chosen(store, game):
                        web = Web(config.pace)
                        with asking(config, store):
                            offer = store.offers(config, web, [game]).get(game)
                            if offer is None:
                                raise LibraryError(f"{store.title} has no game {game}")
                            got = pictures(web, offer, KINDS)
                        remember_chosen(config, arguments.title, {store.id: game})
                        keep(config, store, game, got)
                        announce(store, arguments.title, got, KINDS)
                publish(config, columns)
    except (LibraryError, OSError) as e:
        log(str(e))
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
