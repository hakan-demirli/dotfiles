#!/usr/bin/env python3

import argparse
import fcntl
import json
import os
import re
import socket
import struct
import subprocess
import sys
import tempfile
from collections.abc import Iterator
from contextlib import contextmanager, suppress
from dataclasses import dataclass
from datetime import datetime
from pathlib import Path
from urllib.parse import urlsplit

PROGRAM = "game-saves"
START = "start.sh"
# Each platform has a folder on a device and in the repository, with a folder
# for each game.
PC = "pc"
SWITCH = "switch"
PS2 = "ps2"
CHECKOUT = "saves"
BRANCH = "refs/heads/main"
REMOTE = "refs/remotes/origin/main"
# A Windows game writes into the users of its prefix, and a native game into its home.
WINDOWS = Path("prefix/drive_c/users")
NATIVE = Path("home")
WINDOWS_USERS = frozenset({"Public", "steamuser"})
# The content that this device and the repository had in common last.
BASE = ".saves-base"
# Git does not keep the times of files, and some games sort their saves by them.
TIMES = ".times"
# Eden knows a Switch game by its number only. The name of its folder in the
# repository is for the user, who can change it.
NUMBER = ".number"
EXTRAS = frozenset({TIMES, NUMBER})
# Eden gives its user another number on each device. The number is in this
# file, and the saves of the user are in a folder with that name.
EDEN_USERS = Path("nand/system/save/8000000000000010/su/avators/profiles.dat")
EDEN_SAVES = Path("nand/user/save/0000000000000000")
# A Switch game with its updates has some tens of files.
MOST_FILES = 4096
# All PS2 games write to the memory cards.
CARDS = "Memory cards"
# The save of another device, next to the save that stays in use.
OTHER = re.compile(r"(?P<title>.+) \([^()]+, \d\d \w{3} \d\d\.\d\d(?:, \d+)?\)")
# The mirror on GitHub refuses a file of 100 MiB.
LARGEST = 95 * 1024 * 1024
CONNECT_SECONDS = 4
TRANSFER_SECONDS = 60
NOTIFY_SECONDS = 5
ATTEMPTS = 5


class SavesError(RuntimeError):
    pass


@dataclass(frozen=True)
class Config:
    games: Path
    remote: str
    device: str
    left_out: Path
    eden: Path
    cards: Path


@dataclass(frozen=True)
class Game:
    # Its folder in the repository.
    unit: str
    # It has a lock while the game runs. For a PC game, this is its folder.
    folder: Path
    # Where the game writes. A PC game has one of two places in its folder.
    saves: Path | None = None
    number: str = ""

    @property
    def title(self) -> str:
        return self.unit.partition("/")[2]


@dataclass(frozen=True)
class Saved:
    # A save in a commit that the next push gives to the repository. The marker
    # gets its tree only when the push succeeds.
    marker: Path
    tree: str
    commit: str


def log(message: str) -> None:
    print(f"{PROGRAM}: {message}", file=sys.stderr, flush=True)


def folder_entry(tree: str) -> str:
    return f"040000 tree {tree}"


def literal(path: str) -> str:
    # The name of a game can have the signs of a pattern.
    return f":(literal){path}"


class Repository:
    # The repository with the saves of all devices. Its checkout is for the
    # user: a game never writes there, and git never changes the files of a game.
    def __init__(self, config: Config) -> None:
        self.config = config
        self.checkout = config.games / CHECKOUT
        self.failed = False
        if not (self.checkout / ".git").is_dir():
            self.checkout.mkdir(parents=True, exist_ok=True)
            self.git("init", "--quiet", "--initial-branch=main", str(self.checkout))
        if "origin" in self.git("remote").split():
            self.git("remote", "set-url", "origin", config.remote)
        else:
            self.git("remote", "add", "origin", config.remote)
        self.empty = self.git("hash-object", "-t", "tree", "-w", "--stdin").strip()

    def run(
        self,
        *words: str,
        index: Path | None = None,
        worktree: Path | None = None,
        content: str = "",
        seconds: int | None = None,
    ) -> subprocess.CompletedProcess[str]:
        place = worktree or self.checkout
        identity = {
            f"GIT_{role}_{field}": value
            for role in ("AUTHOR", "COMMITTER")
            for field, value in (
                ("NAME", self.config.device),
                ("EMAIL", f"{self.config.device}@{PROGRAM}"),
            )
        }
        # The program that starts this one can work on another repository.
        inherited = {k: v for k, v in os.environ.items() if not k.startswith("GIT_")}
        environment = inherited | identity | {"GIT_TERMINAL_PROMPT": "0"}
        if words[0] != "init":
            environment |= {
                "GIT_DIR": str(self.checkout / ".git"),
                "GIT_WORK_TREE": str(place),
            }
        if index is not None:
            environment["GIT_INDEX_FILE"] = str(index)
        # The service ends with this program, so git must not go on behind it.
        settings = (
            "commit.gpgSign=false",
            "core.autocrlf=false",
            "core.hooksPath=/dev/null",
            "gc.autoDetach=false",
            "maintenance.autoDetach=false",
        )
        options = [word for setting in settings for word in ("-c", setting)]
        try:
            return subprocess.run(
                ["git", *options, *words],
                cwd=place,
                env=environment,
                input=content,
                capture_output=True,
                encoding="utf-8",
                errors="surrogateescape",
                timeout=seconds,
                check=False,
            )
        except subprocess.TimeoutExpired as e:
            raise SavesError(f"git {words[0]} took more than {seconds} s") from e

    def git(self, *words: str, **options: object) -> str:
        result = self.run(*words, **options)  # type: ignore[arg-type]
        if result.returncode != 0:
            raise SavesError(f"git {' '.join(words)}: {result.stderr.strip()}")
        return result.stdout

    def succeeds(self, *words: str) -> bool:
        return self.run(*words).returncode == 0

    @contextmanager
    def locked(self) -> Iterator[None]:
        descriptor = os.open(self.checkout / ".git", os.O_RDONLY)
        try:
            fcntl.flock(descriptor, fcntl.LOCK_EX)
            yield
        finally:
            os.close(descriptor)

    @contextmanager
    def index(self) -> Iterator[Path]:
        with tempfile.TemporaryDirectory(prefix=f"{PROGRAM}-") as directory:
            yield Path(directory, "index")

    def commit_of(self, name: str) -> str:
        return self.run("rev-parse", "--quiet", "--verify", name).stdout.strip()

    def names(self, tree: str, *options: str) -> list[str]:
        listing = self.git("ls-tree", "-z", "--name-only", *options, tree)
        return listing.split("\0")[:-1]

    # The trees of the saves

    def not_saves(self, live: Path) -> Iterator[str]:
        # Wine links the folders of a user to each other. A link is not a save.
        for directory, folders, files in os.walk(live):
            for name in (*folders, *files):
                path = Path(directory, name)
                relative = str(path.relative_to(live))
                if path.is_symlink():
                    yield relative
                elif name in files and path.stat().st_size > LARGEST:
                    if not self.left_out(live, relative):
                        log(f"{path} is too large for the repository")
                    yield relative

    def patterns(self) -> tuple[str, str]:
        return "-c", f"core.excludesFile={self.config.left_out}"

    def left_out(self, live: Path, name: str) -> bool:
        words = ("check-ignore", "--quiet", "--no-index", f"./{name}")
        return self.run(*self.patterns(), *words, worktree=live).returncode == 0

    def read(self, live: Path) -> str:
        # The saves in the folder of a game, as a tree.
        if not live.is_dir():
            return self.empty
        skipped = [f":(exclude,literal){path}" for path in self.not_saves(live)]
        with self.index() as index:
            self.git(
                *self.patterns(),
                "add",
                "--all",
                "--",
                ".",
                *skipped,
                index=index,
                worktree=live,
            )
            return self.git("write-tree", index=index).strip()

    def write(self, live: Path, old: str, stored: str) -> None:
        # Gives a game the saves of the repository in place of the old ones.
        # What is not a save stays. Git refuses when the old ones changed.
        new = self.content(stored)
        live.mkdir(parents=True, exist_ok=True)
        with self.index() as index:
            self.git("read-tree", old, index=index)
            self.git("update-index", "--refresh", index=index, worktree=live)
            self.git("read-tree", "-m", "-u", old, new, index=index, worktree=live)
        times = self.times(stored)
        for name in self.names(new, "-r"):
            if name in times:
                os.utime(live / name, ns=(times[name], times[name]))

    def stored(self, unit: str, commit: str) -> str:
        # The folder of a game in the repository.
        if not commit:
            return self.empty
        return self.commit_of(f"{commit}:{unit}") or self.empty

    def entry(self, unit: str, commit: str) -> str:
        # The mode, the type and the object that a commit has under a name.
        if not commit:
            return ""
        listing = self.git("ls-tree", "-z", commit, "--", literal(unit))
        return listing.partition("\t")[0]

    def replaced(self, tree: str, path: str, entry: str) -> str:
        # The tree with another entry at a path, or with none.
        name, _, rest = path.partition("/")
        lines = self.git("ls-tree", "-z", tree).split("\0")[:-1]
        entries = {key: value for value, _, key in (x.partition("\t") for x in lines)}
        old = entries.pop(name, "")
        if rest:
            below = old.split()[-1] if old.startswith("040000") else self.empty
            changed = self.replaced(below, rest, entry)
            entry = "" if changed == self.empty else folder_entry(changed)
        if entry:
            entries[name] = entry
        listing = "".join(f"{value}\t{key}\0" for key, value in entries.items())
        return self.git("mktree", "-z", content=listing).strip()

    def content(self, stored: str) -> str:
        entries = self.git("ls-tree", "-z", stored).split("\0")[:-1]
        saves = [entry for entry in entries if entry.split("\t", 1)[1] not in EXTRAS]
        if saves == entries:
            return stored
        listing = "".join(f"{entry}\0" for entry in saves)
        return self.git("mktree", "-z", content=listing).strip()

    def with_extras(self, tree: str, live: Path, number: str) -> str:
        times = {
            name: (live / name).stat().st_mtime_ns for name in self.names(tree, "-r")
        }
        extras = {
            TIMES: json.dumps(times, indent=1, sort_keys=True, ensure_ascii=False)
        }
        if number:
            extras[NUMBER] = number
        listing = self.git("ls-tree", "-z", tree)
        for name, text in extras.items():
            blob = self.git("hash-object", "-w", "--stdin", content=f"{text}\n").strip()
            listing += f"100644 blob {blob}\t{name}\0"
        return self.git("mktree", "-z", content=listing).strip()

    def switch_titles(self) -> dict[str, str]:
        # The Switch games of the repository, by their numbers.
        commit = self.commit_of(REMOTE)
        titles = {}
        for name in self.names(self.stored(SWITCH, commit)):
            result = self.run("cat-file", "blob", f"{commit}:{SWITCH}/{name}/{NUMBER}")
            if result.returncode == 0 and not OTHER.fullmatch(name):
                titles[result.stdout.strip()] = name
        return titles

    def times(self, stored: str) -> dict[str, int]:
        result = self.run("cat-file", "blob", f"{stored}:{TIMES}")
        if result.returncode != 0:
            return {}
        try:
            return {
                str(name): int(time) for name, time in json.loads(result.stdout).items()
            }
        except (ValueError, TypeError, AttributeError) as e:
            raise SavesError(f"cannot read the times of {stored}: {e}") from e

    def commit(
        self, parent: str, units: dict[str, str], message: str, merged: str = ""
    ) -> str:
        tree = self.commit_of(f"{parent}^{{tree}}") if parent else self.empty
        for unit, entry in units.items():
            tree = self.replaced(tree, unit, entry)
        parents = [word for name in (parent, merged) if name for word in ("-p", name)]
        return self.git("commit-tree", tree, *parents, "-m", message).strip()

    # The exchange with the other devices

    def push(self, commit: str) -> bool:
        # Another device can push at the same time. Then this one starts again.
        result = self.run(
            "push", "origin", f"{commit}:{BRANCH}", seconds=TRANSFER_SECONDS
        )
        if result.returncode == 0:
            return True
        if "rejected]" in result.stderr:
            return False
        raise SavesError(f"cannot push the saves: {result.stderr.strip()}")

    def publish_edits(self) -> bool:
        # The user can change the checkout: to choose one of two saves, or to
        # take an old save from the history. The games get what is there then.
        everything = ("-c", "core.excludesFile=/dev/null")
        if self.git(*everything, "status", "--porcelain"):
            self.git(*everything, "add", "--all")
            self.git(
                "commit", "--quiet", "-m", f"Changed by hand on {self.config.device}"
            )
        head, remote = self.commit_of("HEAD"), self.commit_of(REMOTE)
        if not head or (remote and self.follows(remote, head)):
            return True
        if remote and not self.follows(head, remote):
            head = self.merge(head, remote)
        return self.push(head)

    def follows(self, commit: str, older: str) -> bool:
        return self.succeeds("merge-base", "--is-ancestor", older, commit)

    def merge(self, head: str, remote: str) -> str:
        # Another device changed the repository since the user saw it. The files
        # of a game stay together, so this has no conflicts. What the user chose
        # stays, and a save that the user did not see stays next to it.
        base = self.run("merge-base", head, remote).stdout.strip()
        listing = self.git(
            "diff", "--name-only", "--no-renames", "-z", base or self.empty, head
        )
        units = frozenset(
            "/".join(name.split("/")[:2]) for name in listing.split("\0")[:-1]
        )
        changes: dict[str, str] = {}
        for unit in sorted(units):
            old, chosen, new = (self.entry(unit, c) for c in (base, head, remote))
            if new in (old, chosen):
                changes[unit] = chosen
            elif chosen:
                changes[unit] = chosen
                if new:
                    changes[self.name_of_other(unit, remote, units)] = new
        message = f"Changed by hand on {self.config.device}"
        return self.commit(remote, changes, message, merged=head)

    def follow(self) -> None:
        if not self.commit_of(REMOTE):
            return
        if self.commit_of("HEAD"):
            self.git("merge", "--quiet", "--ff-only", REMOTE)
        else:
            self.git("reset", "--quiet", "--hard", REMOTE)

    def others(self) -> set[str]:
        # The saves of other devices that wait for a choice of the user.
        commit = self.commit_of(REMOTE)
        return {
            f"{platform}/{name}"
            for platform in (PC, SWITCH, PS2)
            for name in self.names(self.stored(platform, commit))
            if OTHER.fullmatch(name)
        }

    def others_of(self, game: Game, commit: str) -> dict[str, str]:
        # The saves of other devices next to the one of a game, by their folders.
        platform = game.unit.partition("/")[0]
        return {
            f"{platform}/{name}": self.content(
                self.stored(f"{platform}/{name}", commit)
            )
            for name in self.names(self.stored(platform, commit))
            if (match := OTHER.fullmatch(name)) and match["title"] == game.title
        }

    def name_of_other(
        self, unit: str, commit: str, taken: frozenset[str] = frozenset()
    ) -> str:
        last = self.git("log", "-1", "--format=%an%x00%ct", commit, "--", literal(unit))
        device, time = last.strip().split("\0")
        when = datetime.fromtimestamp(int(time)).strftime("%d %b %H.%M")
        name, number = f"{unit} ({device}, {when})", 2
        while name in taken or self.stored(name, commit) != self.empty:
            name, number = f"{unit} ({device}, {when}, {number})", number + 1
        return name

    def place(self, game: Game, saves: str) -> Path | None:
        # Where the game writes on this device. When a PC game did not start here
        # yet, its saves tell where they belong.
        if game.saves is not None:
            return game.saves
        found = next((p for p in (WINDOWS, NATIVE) if (game.folder / p).is_dir()), None)
        if saves == self.empty:
            return found
        windows = WINDOWS_USERS.intersection(self.names(saves))
        expected = WINDOWS if windows else NATIVE
        if found not in (None, expected):
            raise SavesError(
                f"{game.title} is for another system here than on the other devices"
            )
        return expected

    def exchange(self, games: list[Game]) -> bool:
        # Gives the games the newer saves of the repository, and gives the
        # repository the newer saves of the games.
        start = head = self.commit_of(REMOTE)
        pushed: list[Saved] = []
        self.failed = False
        # A game that starts now waits for the files only, not for the network.
        with at_rest(games) as resting:
            for game in resting:
                try:
                    saved = self.compare(game, head)
                except (SavesError, OSError) as e:
                    # The other games get their saves.
                    log(f"cannot exchange the saves of {game.title}: {e}")
                    self.failed = True
                    continue
                if saved is not None:
                    pushed.append(saved)
                    head = saved.commit
        if head != start and not self.push(head):
            return False
        for saved in pushed:
            saved.marker.write_text(f"{saved.tree}\n")
        return True

    def compare(self, game: Game, head: str) -> Saved | None:
        stored = self.stored(game.unit, head)
        remote = self.content(stored)
        place = self.place(game, remote)
        if place is None:
            return None
        live = game.folder / place
        marker = live / BASE
        base = marker.read_text().strip() if marker.is_file() else self.empty
        local = self.read(live)
        if local == remote:
            if local not in (base, self.empty):
                marker.write_text(f"{local}\n")
            return None
        others = self.others_of(game, head)
        if others and local != self.empty and local in (base, *others.values()):
            # Two devices have different progress. Every device keeps the save
            # that it shows until the user chooses.
            log(f"{game.title} has two saves, and keeps the one of this device")
            return None
        if remote != self.empty and local in (base, self.empty):
            self.write(live, local, stored)
            marker.write_text(f"{remote}\n")
            log(f"{game.title} has the newer save of another device now")
            return None
        saves = self.with_extras(local, live, game.number)
        units = {game.unit: folder_entry(saves)}
        # An older save of this device is not one of two any more.
        units |= {name: "" for name, content in others.items() if content == base}
        if remote in (base, self.empty):
            log(f"saved {game.title}")
        else:
            other = self.name_of_other(game.unit, head)
            units[other] = folder_entry(stored)
            log(f"{game.title} has two saves, the other one is in {other}")
        message = f"{game.title} from {self.config.device}"
        return Saved(marker, local, self.commit(head, units, message))


def folders(directory: Path) -> list[Path]:
    if not directory.is_dir():
        return []
    return sorted(entry for entry in directory.iterdir() if entry.is_dir())


def emulator(platform: str) -> Path:
    # game-run has a lock on this folder while the emulator runs.
    runtime = os.environ.get("XDG_RUNTIME_DIR", f"/run/user/{os.getuid()}")
    folder = Path(runtime, PROGRAM, platform)
    folder.mkdir(parents=True, exist_ok=True)
    return folder


def pc_games(config: Config) -> list[Game]:
    return [
        Game(f"{PC}/{folder.name}", folder)
        for folder in folders(config.games / PC)
        if (folder / START).is_file()
    ]


def eden_user(eden: Path) -> str | None:
    # The first user. Without the file, Eden did not start on this device yet.
    try:
        low, high = struct.unpack_from("<QQ", (eden / EDEN_USERS).read_bytes(), 16)
    except FileNotFoundError:
        return None
    except struct.error as e:
        raise SavesError(f"cannot read the users of Eden: {e}") from e
    return f"{high:016X}{low:016X}"


def number_of(rom: Path) -> str | None:
    # An NSP file starts with a list of its files. The name of a ticket starts
    # with the number of the game, or of an update of the game.
    with rom.open("rb") as file:
        header = file.read(16)
        if len(header) < 16 or not header.startswith(b"PFS0"):
            return None
        count, size = struct.unpack_from("<II", header, 4)
        if count > MOST_FILES or size > MOST_FILES * 64:
            return None
        entries, names = file.read(count * 24), file.read(size)
    if len(entries) < count * 24:
        return None
    tickets = []
    for (start,) in struct.iter_unpack("<16xI4x", entries):
        name = names[start:].split(b"\0", 1)[0].decode(errors="replace")
        if match := re.fullmatch(r"([0-9a-f]{16})[0-9a-f]{16}\.tik", name):
            tickets.append(int(match[1], 16) & ~0xFFF)
    return f"{min(tickets):016X}" if tickets else None


def switch_games(config: Config, known: dict[str, str]) -> list[Game]:
    user = eden_user(config.eden)
    if user is None:
        return []
    saves = config.eden / EDEN_SAVES / user
    roms = config.games / SWITCH
    files = {
        number: rom.stem
        for rom in (sorted(roms.glob("*.nsp")) if roms.is_dir() else ())
        if (number := number_of(rom)) is not None
    }
    here = {folder.name for folder in folders(saves)}
    return [
        Game(
            f"{SWITCH}/{known.get(number) or files.get(number) or number}",
            emulator(SWITCH),
            saves / number,
            number,
        )
        for number in sorted(here | known.keys())
    ]


def ps2_games(config: Config) -> list[Game]:
    if not config.cards.is_dir():
        return []
    return [Game(f"{PS2}/{CARDS}", emulator(PS2), config.cards)]


@contextmanager
def at_rest(games: list[Game]) -> Iterator[list[Game]]:
    # A game that runs has a lock on its folder. Its saves are not complete
    # yet, and it would not see new ones.
    descriptors = []
    resting: dict[Path, bool] = {}
    try:
        for folder in dict.fromkeys(game.folder for game in games):
            descriptor = os.open(folder, os.O_RDONLY)
            descriptors.append(descriptor)
            try:
                fcntl.flock(descriptor, fcntl.LOCK_EX | fcntl.LOCK_NB)
            except BlockingIOError:
                log(f"{folder.name} runs, its saves come after it")
            else:
                resting[folder] = True
        yield [game for game in games if game.folder in resting]
    finally:
        for descriptor in descriptors:
            os.close(descriptor)


def reachable(remote: str) -> bool:
    address = urlsplit(remote)
    if address.hostname is None:
        return True
    port = address.port or (443 if address.scheme == "https" else 80)
    try:
        with socket.create_connection((address.hostname, port), CONNECT_SECONDS):
            return True
    except OSError:
        return False


def tell(repository: Repository, unit: str) -> None:
    folder = repository.checkout / unit
    match = OTHER.fullmatch(folder.name)
    title = match["title"] if match else folder.name
    message = (
        f"Each device keeps its own until you choose. In {folder.parent}, delete "
        f"{title} or {folder.name}, and give the one that stays the name {title}."
    )
    with suppress(OSError, subprocess.TimeoutExpired):
        subprocess.run(
            ["notify-send", f"--app-name={PROGRAM}", f"Two saves of {title}", message],
            capture_output=True,
            timeout=NOTIFY_SECONDS,
            check=False,
        )


def sync(config: Config) -> bool:
    if not reachable(config.remote):
        log("no connection, the saves stay on this device until the next run")
        return True
    repository = Repository(config)
    with repository.locked():
        before = repository.others()
        for _ in range(ATTEMPTS):
            repository.git("fetch", "--quiet", "origin", seconds=TRANSFER_SECONDS)
            if not repository.publish_edits():
                continue
            games = [
                *pc_games(config),
                *switch_games(config, repository.switch_titles()),
                *ps2_games(config),
            ]
            if repository.exchange(games):
                break
        else:
            raise SavesError("the other devices change the saves too often")
        repository.follow()
        for unit in sorted(repository.others() - before):
            tell(repository, unit)
        return not repository.failed


def parse_arguments(argv: list[str] | None) -> Config:
    parser = argparse.ArgumentParser(
        prog=PROGRAM,
        description="Exchange the saves of the games with the other devices, through a git repository.",
    )
    parser.add_argument("--games", type=Path, required=True)
    parser.add_argument("--remote", required=True)
    parser.add_argument("--device", required=True)
    parser.add_argument("--left-out", type=Path, required=True)
    parser.add_argument("--eden", type=Path, required=True)
    parser.add_argument("--cards", type=Path, required=True)
    arguments = parser.parse_args(argv)
    return Config(
        games=arguments.games,
        remote=arguments.remote,
        device=arguments.device,
        left_out=arguments.left_out,
        eden=arguments.eden,
        cards=arguments.cards,
    )


def main(argv: list[str] | None = None) -> int:
    try:
        return 0 if sync(parse_arguments(argv)) else 1
    except (SavesError, OSError) as e:
        log(str(e))
        return 1


if __name__ == "__main__":
    sys.exit(main())
