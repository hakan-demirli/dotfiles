#!/usr/bin/env python3

import argparse
import asyncio
import fcntl
import http.client
import json
import os
import shutil
import struct
import sys
import tempfile
import unicodedata
import urllib.error
import urllib.request
import zlib
from collections.abc import Iterable, Iterator
from contextlib import contextmanager
from dataclasses import dataclass, replace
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
# The word that the user gives in place of the id of an app, for a game that Steam does not have.
NO_APP = "none"
# A name can be with or without them: Baldur's Gate and Baldurs Gate are one name.
APOSTROPHES = "'\u2019"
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


@dataclass(frozen=True)
class Game:
    # A game of the library. Steam can have its pictures. A game of this device
    # can also have pictures of its own, which the user put next to it.
    title: str
    fields: dict[str, Any]
    own: Pictures | None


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
class App:
    id: int
    name: str


@dataclass(frozen=True)
class Matches:
    # The Steam app of a title, or no app for a title that Steam does not have.
    # The user chose some of them, and the search found the others.
    chosen: dict[str, int | None]
    found: dict[str, int | None]

    def known(self, title: str) -> bool:
        return title in self.chosen or title in self.found

    def app(self, title: str) -> int | None:
        # The choice of the user is above the answer of the search.
        if title in self.chosen:
            return self.chosen[title]
        return self.found.get(title)


@dataclass(frozen=True)
class Picture:
    extension: str
    data: bytes


@dataclass(frozen=True)
class SteamArt:
    # The pictures of an app on Steam. An app can be without a wide picture and without a logo.
    title: str
    art: Picture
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
class Config:
    library: Path
    games: Path
    shell: str
    stream: str
    steam: str
    search: str
    hero: tuple[str, ...]
    logo: tuple[str, ...]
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
            steam=str(raw["steam"]),
            search=str(raw["search"]),
            hero=tuple(str(url) for url in raw["hero"]),
            logo=tuple(str(url) for url in raw["logo"]),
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
    except (OSError, ValueError, KeyError, TypeError) as e:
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


def game_directories(config: Config) -> list[Path]:
    # A game is a directory of the games folder that holds start.sh. The name
    # of the directory is the title of the game.
    if not config.games.is_dir():
        return []
    return [
        directory
        for directory in sorted(
            config.games.iterdir(), key=lambda path: path.name.lower()
        )
        if (directory / START).is_file()
    ]


def game_pictures(directory: Path) -> Pictures:
    # The pictures of one game in a folder of its own: next to a game of this
    # device, or in the folder of a Steam app.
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
            system.directory.iterdir(), key=lambda path: path.name.lower()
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
        )
        for path in rom_files(system)
    ]


def fetch(url: str) -> bytes:
    try:
        with urllib.request.urlopen(url, timeout=FETCH_TIMEOUT_SECONDS) as response:
            return response.read()
    except urllib.error.HTTPError as e:
        if e.code == HTTPStatus.NOT_FOUND:
            raise Missing(f"{url} is not there") from e
        # An address that refuses to answer now has too much work, or a limit of requests.
        raise Unreachable(f"cannot get {url}: {e}") from e
    except (OSError, http.client.HTTPException) as e:
        raise Unreachable(f"cannot get {url}: {e}") from e
    except ValueError as e:
        raise LibraryError(f"cannot get {url}: {e}") from e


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
    # Steam gives a logo in the middle of a clear picture, and the home screen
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


def picture(url: str) -> Picture:
    extension = PurePosixPath(urlsplit(url).path).suffix.lower().removeprefix(".")
    if extension not in ART_EXTENSIONS:
        raise LibraryError(f"Steam gave a picture of an unknown type: {url}")
    return Picture(extension, fetch(url))


def first_picture(urls: tuple[str, ...], app: int) -> Picture | None:
    # Steam has a picture in two sizes, in one size or not at all. The first
    # address that has a picture gives it.
    for url in urls:
        try:
            return picture(url.replace("{id}", str(app)))
        except Missing:
            continue
    return None


def steam_art(config: Config, app: int) -> SteamArt:
    answer = fetch(config.steam.replace("{id}", str(app)))
    try:
        entry = json.loads(answer)[str(app)]
        if not entry["success"]:
            raise LibraryError(f"Steam has no app {app}")
        title = str(entry["data"]["name"])
        url = str(entry["data"]["header_image"])
    except (ValueError, KeyError, TypeError) as e:
        raise LibraryError(f"Steam gave an unknown answer for the app {app}") from e
    logo = first_picture(config.logo, app)
    return SteamArt(
        title=title,
        art=picture(url),
        hero=first_picture(config.hero, app),
        logo=None if logo is None else cut(logo),
    )


def words(name: str) -> tuple[str, ...]:
    # The words of a name without their case, their accents and their signs:
    # ELDEN RING and Elden Ring are one name, with or without a trademark sign.
    letters = (
        letter
        for letter in unicodedata.normalize("NFD", name.casefold())
        if letter not in APOSTROPHES and unicodedata.category(letter) != "Mn"
    )
    return tuple(
        "".join(letter if letter.isalnum() else " " for letter in letters).split()
    )


def closest(title: str, apps: list[App]) -> App | None:
    # Steam answers with the apps that are like the title, and not with the
    # game first: Hades II is before Hades. So the app with the name of the
    # title is the game. Without one, it is the first app whose name starts
    # with the title: Okami is Okami HD. Any other app is not the game.
    wanted = words(title)
    if not wanted:
        return None
    named = [(words(app.name), app) for app in apps]
    same = [app for name, app in named if name == wanted]
    longer = [app for name, app in named if name[: len(wanted)] == wanted]
    return next(iter(same + longer), None)


def search(config: Config, title: str) -> App | None:
    answer = fetch(config.search.replace("{title}", quote(title, safe="")))
    try:
        apps = [
            App(int(item["id"]), str(item["name"]))
            for item in json.loads(answer)["items"]
            if item["type"] == "app"
        ]
    except (ValueError, KeyError, TypeError) as e:
        raise LibraryError(f"Steam gave an unknown answer for the title {title}") from e
    return closest(title, apps)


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


def read_matches(config: Config) -> Matches:
    def apps(raw: Any) -> dict[str, int | None]:
        if not isinstance(raw, dict) or not all(
            app is None or (type(app) is int and app > 0) for app in raw.values()
        ):
            raise ValueError("a title does not have the id of a Steam app")
        return raw

    try:
        text = config.matches.read_text()
    except FileNotFoundError:
        return Matches(chosen={}, found={})
    try:
        raw = json.loads(text)
        return Matches(chosen=apps(raw["chosen"]), found=apps(raw["found"]))
    except (ValueError, KeyError, TypeError) as e:
        raise LibraryError(f"cannot read {config.matches}: {e}") from e


def write_matches(config: Config, matches: Matches) -> None:
    write(
        config.matches,
        {
            "chosen": dict(sorted(matches.chosen.items())),
            "found": dict(sorted(matches.found.items())),
        },
    )


def remember_found(config: Config, title: str, app: int | None) -> None:
    with locked(config):
        matches = read_matches(config)
        write_matches(config, replace(matches, found={**matches.found, title: app}))


def remember_chosen(config: Config, title: str, app: int | None) -> None:
    with locked(config):
        matches = read_matches(config)
        write_matches(config, replace(matches, chosen={**matches.chosen, title: app}))


def app_directory(config: Config, app: int) -> Path:
    return config.pictures / str(app)


def keep(config: Config, app: int, steam: SteamArt) -> None:
    # The folder of an app is there when all its pictures are there. So the
    # pictures go into another folder first, which then becomes the folder of the app.
    config.pictures.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=config.pictures, prefix=".") as temporary:
        fresh = Path(temporary) / str(app)
        fresh.mkdir()
        for name, picture in (
            (COVER, steam.art),
            (HERO, steam.hero),
            (LOGO, steam.logo),
        ):
            if picture is not None:
                (fresh / f"{name}.{picture.extension}").write_bytes(picture.data)
        with locked(config):
            shutil.rmtree(app_directory(config, app), ignore_errors=True)
            os.replace(fresh, app_directory(config, app))


def announce(title: str, steam: SteamArt) -> None:
    log(f"{title} has the pictures of {steam.title}")
    for kind, picture in (("wide picture", steam.hero), ("logo", steam.logo)):
        if picture is None:
            log(f"Steam has no {kind} of {steam.title}")


def stream(config: Config, host: Host, title: str) -> dict[str, Any]:
    return {
        "detail": f"Streams from {host.id}",
        "command": [config.stream, "start", host.id, title],
        # The host stops when the stream ended, however it ended.
        "release": [config.stream, "stop", host.id],
        "window": STREAM_WINDOW,
        "reports": True,
    }


def streamed(config: Config, host: Host, titles: list[str]) -> list[Game | Shortcut]:
    # The games of a host are not on this device, so no picture is next to them.
    return [
        Shortcut(title, stream(config, host, title))
        if title == DESKTOP
        else Game(title, stream(config, host, title), own=None)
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
                games or [], key=str.lower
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
                Shortcut(
                    program.title,
                    {"detail": "App", "command": list(program.command)},
                )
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
    # The pictures that the user put next to a game are above the pictures from Steam.
    app = matches.app(game.title)
    return art(
        ([] if game.own is None else [game.own])
        + ([] if app is None else [game_pictures(app_directory(config, app))])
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
                        **(
                            shown(config, entry, matches)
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


def illustrate(config: Config, title: str) -> bool:
    # Gets the pictures of a game from Steam, and tells if the library has
    # other pictures after that. A title asks Steam one time for its app, and
    # the answer stays: also the answer that Steam does not have the game.
    matches = read_matches(config)
    searched = not matches.known(title)
    if searched:
        found = search(config, title)
        remember_found(config, title, None if found is None else found.id)
        if found is None:
            log(f"Steam has no game with the title {title}")
        else:
            log(f"{title} is {found.name} on Steam, the app {found.id}")
        # The user can choose an app for the title in the time of the search.
        matches = read_matches(config)
    app = matches.app(title)
    if app is None:
        return False
    if app_directory(config, app).is_dir():
        # Another title has the same app, so its pictures are there.
        return searched
    steam = steam_art(config, app)
    keep(config, app, steam)
    announce(title, steam)
    return True


def fill(config: Config, columns: list[Column]) -> None:
    # The library has the pictures of a game from the moment that they are
    # there, so the home screen shows them while the other games get theirs.
    for title in game_titles(columns):
        try:
            if illustrate(config, title):
                publish(config, columns)
        except Unreachable as e:
            # Without the network, each of the other games waits as long for no answer.
            log(
                f"Steam does not answer, so the other pictures come with the next sync: {e}"
            )
            return
        except LibraryError as e:
            log(str(e))


def steam_app(text: str) -> int | None:
    if text == NO_APP:
        return None
    try:
        app = int(text)
    except ValueError:
        app = 0
    if app <= 0:
        raise argparse.ArgumentTypeError(f"{text} is not the id of a Steam app")
    return app


def parse_arguments(argv: list[str] | None) -> argparse.Namespace:
    parser = argparse.ArgumentParser(
        prog=PROGRAM,
        description="List the games of this device and of the streaming hosts for the home screen.",
    )
    commands = parser.add_subparsers(dest="command", required=True)
    commands.add_parser("sync", help="write the library of the home screen")
    cover = commands.add_parser(
        "art", help="choose the Steam app that gives the pictures of a game"
    )
    cover.add_argument("title", help="the title of the game on the home screen")
    cover.add_argument(
        "app",
        type=steam_app,
        metavar="STEAM_ID",
        help=f"the id of the game on Steam, or {NO_APP} for a game that Steam does not have",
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
                # The home screen has the games before Steam gives their pictures.
                publish(config, columns)
                fill(config, columns)
            case "art":
                columns = asyncio.run(listed(config))
                if arguments.title not in game_titles(columns):
                    raise LibraryError(
                        f"{arguments.title} is not a game of the library"
                    )
                if arguments.app is None:
                    remember_chosen(config, arguments.title, None)
                    log(f"{arguments.title} has no pictures from Steam")
                else:
                    steam = steam_art(config, arguments.app)
                    keep(config, arguments.app, steam)
                    remember_chosen(config, arguments.title, arguments.app)
                    announce(arguments.title, steam)
                publish(config, columns)
    except (LibraryError, OSError) as e:
        log(str(e))
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
