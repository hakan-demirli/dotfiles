#!/usr/bin/env python3

import argparse
import asyncio
import json
import os
import sys
from dataclasses import dataclass
from pathlib import Path
from typing import Any

PROGRAM = "game-library"
DESKTOP = "Desktop"
START = "start.sh"
COVER = "cover"
STREAM_WINDOW = " - Moonlight$"
ART_EXTENSIONS = ("png", "jpg", "jpeg", "webp")
CONNECT_TIMEOUT_SECONDS = 4
QUERY_TIMEOUT_SECONDS = 10


class LibraryError(RuntimeError):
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
class Config:
    library: Path
    games: Path
    shell: str
    stream: str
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


def column(
    id: str, title: str, kind: str, items: list[dict[str, Any]]
) -> dict[str, Any]:
    # The id of a game names it in the library, for the settings that a game keeps.
    return {
        "id": id,
        "title": title,
        "kind": kind,
        "items": [{"id": f"{id}/{item['title']}", **item} for item in items],
    }


def art(directory: Path, name: str) -> dict[str, str]:
    # The cover of a game is a picture in the directory, with this name.
    for extension in ART_EXTENSIONS:
        picture = directory / f"{name}.{extension}"
        if picture.is_file():
            return {"art": str(picture)}
    return {}


def local_games(config: Config) -> list[dict[str, Any]]:
    # A game is a directory of the games folder that holds start.sh. The name
    # of the directory is the title of the game.
    if not config.games.is_dir():
        return []
    return [
        {
            "title": directory.name,
            "detail": "On this device",
            "command": [config.shell, str(directory / START)],
            "directory": str(directory),
            **art(directory, COVER),
        }
        for directory in sorted(
            config.games.iterdir(), key=lambda path: path.name.lower()
        )
        if (directory / START).is_file()
    ]


def roms(system: System) -> list[dict[str, Any]]:
    if not system.directory.is_dir():
        return []
    return [
        {
            "title": path.stem,
            "detail": system.title,
            "command": [*system.emulator, str(path)],
            # A game of a system is one file, so its cover has the name of the file.
            **art(system.directory, path.stem),
        }
        for path in sorted(
            system.directory.iterdir(), key=lambda path: path.name.lower()
        )
        if path.is_file() and path.suffix.lower().removeprefix(".") in system.extensions
    ]


def streamed(config: Config, host: Host, titles: list[str]) -> list[dict[str, Any]]:
    return [
        {
            "title": title,
            "detail": f"Streams from {host.id}",
            "command": [config.stream, "start", host.id, title],
            # The host stops when the stream ended, however it ended.
            "release": [config.stream, "stop", host.id],
            "window": STREAM_WINDOW,
            "reports": True,
        }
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


async def build(config: Config) -> dict[str, Any]:
    listings = await asyncio.gather(*(query(host) for host in config.hosts))
    previous = previous_titles(config)
    columns = [column("games", "Games", "games", local_games(config))]
    for host, games in zip(config.hosts, listings, strict=True):
        if games is None and host.id in previous:
            # The host keeps the games it listed last, so they stay while it is offline.
            titles = previous[host.id]
        else:
            titles = ([DESKTOP] if host.desktop else []) + sorted(
                games or [], key=str.lower
            )
        columns.append(column(host.id, host.id, "host", streamed(config, host, titles)))
    for system in config.systems:
        # The folder of a system is the place to put its games, so it is there before them.
        system.directory.mkdir(parents=True, exist_ok=True)
        columns.append(column(system.id, system.title, "system", roms(system)))
    columns.append(
        column(
            "programs",
            "Apps",
            "programs",
            [
                {
                    "title": program.title,
                    "detail": "App",
                    "command": list(program.command),
                }
                for program in config.programs
            ],
        )
    )
    return {"columns": columns}


def write(path: Path, library: dict[str, Any]) -> bool:
    text = json.dumps(library, indent=2) + "\n"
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


def parse_arguments(argv: list[str] | None) -> argparse.Namespace:
    parser = argparse.ArgumentParser(
        prog=PROGRAM,
        description="List the games of this device and of the streaming hosts for the home screen.",
    )
    commands = parser.add_subparsers(dest="command", required=True)
    commands.add_parser("sync", help="write the library of the home screen")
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
                if write(config.library, asyncio.run(build(config))):
                    log("the library changed")
    except (LibraryError, OSError) as e:
        log(str(e))
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
