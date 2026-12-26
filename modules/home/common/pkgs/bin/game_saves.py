#!/usr/bin/env python3

import argparse
import fcntl
import json
import os
import re
import socket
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
# Each PC game has a folder here, and a folder with that name in the repository.
PLATFORM = "pc"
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


@dataclass(frozen=True)
class Game:
    title: str
    folder: Path

    @property
    def unit(self) -> str:
        return f"{PLATFORM}/{self.title}"


@dataclass(frozen=True)
class Saved:
    # A save in a commit that the next push gives to the repository. The marker
    # gets its tree only when the push succeeds.
    marker: Path
    tree: str
    commit: str


def log(message: str) -> None:
    print(f"{PROGRAM}: {message}", file=sys.stderr, flush=True)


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
        environment = os.environ | identity | {"GIT_TERMINAL_PROMPT": "0"}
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

    def content(self, stored: str) -> str:
        entries = self.git("ls-tree", "-z", stored).split("\0")[:-1]
        saves = [entry for entry in entries if entry.split("\t", 1)[1] != TIMES]
        if saves == entries:
            return stored
        listing = "".join(f"{entry}\0" for entry in saves)
        return self.git("mktree", "-z", content=listing).strip()

    def with_times(self, tree: str, live: Path) -> str:
        times = {
            name: (live / name).stat().st_mtime_ns for name in self.names(tree, "-r")
        }
        text = json.dumps(times, indent=1, sort_keys=True, ensure_ascii=False) + "\n"
        blob = self.git("hash-object", "-w", "--stdin", content=text).strip()
        listing = self.git("ls-tree", "-z", tree)
        listing += f"100644 blob {blob}\t{TIMES}\0"
        return self.git("mktree", "-z", content=listing).strip()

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

    def commit(self, parent: str, units: dict[str, str], message: str) -> str:
        with self.index() as index:
            if parent:
                self.git("read-tree", parent, index=index)
            for unit, tree in units.items():
                self.git(
                    "rm",
                    "-r",
                    "--force",
                    "--quiet",
                    "--cached",
                    "--ignore-unmatch",
                    "--",
                    literal(unit),
                    index=index,
                )
                self.git("read-tree", f"--prefix={unit}/", tree, index=index)
            tree = self.git("write-tree", index=index).strip()
        parents = ("-p", parent) if parent else ()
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
        if not head or (
            remote and self.succeeds("merge-base", "--is-ancestor", head, remote)
        ):
            return True
        if remote and not self.succeeds("rebase", "--quiet", "-X", "theirs", remote):
            self.succeeds("rebase", "--abort")
            raise SavesError(
                f"{self.checkout} has changes that do not fit to the changes of another device"
            )
        return self.push(self.commit_of("HEAD"))

    def follow(self) -> None:
        if not self.commit_of(REMOTE):
            return
        if self.commit_of("HEAD"):
            self.git("merge", "--quiet", "--ff-only", REMOTE)
        else:
            self.git("reset", "--quiet", "--hard", REMOTE)

    def others(self) -> set[str]:
        # The saves of other devices that wait for a choice of the user.
        tree = self.stored(PLATFORM, self.commit_of(REMOTE))
        return {name for name in self.names(tree) if OTHER.fullmatch(name)}

    def name_of_other(self, unit: str, commit: str) -> str:
        last = self.git("log", "-1", "--format=%an%x00%ct", commit, "--", literal(unit))
        device, time = last.strip().split("\0")
        when = datetime.fromtimestamp(int(time)).strftime("%d %b %H.%M")
        name, number = f"{unit} ({device}, {when})", 2
        while self.stored(name, commit) != self.empty:
            name, number = f"{unit} ({device}, {when}, {number})", number + 1
        return name

    def place(self, game: Game, saves: str) -> Path | None:
        # Where the game writes on this device. When it did not start here yet,
        # its saves tell where they belong.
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
        if remote != self.empty and local in (base, self.empty):
            self.write(live, local, stored)
            marker.write_text(f"{remote}\n")
            log(f"{game.title} has the newer save of another device now")
            return None
        units = {game.unit: self.with_times(local, live)}
        if remote in (base, self.empty):
            log(f"saved {game.title}")
        else:
            other = self.name_of_other(game.unit, head)
            units[other] = stored
            log(f"{game.title} has two saves, the other one is in {other}")
        message = f"{game.title} from {self.config.device}"
        return Saved(marker, local, self.commit(head, units, message))


def found(folder: Path) -> list[Game]:
    if not folder.is_dir():
        return []
    return [
        Game(directory.name, directory)
        for directory in sorted(folder.iterdir())
        if (directory / START).is_file()
    ]


@contextmanager
def at_rest(games: list[Game]) -> Iterator[list[Game]]:
    # A game that runs has a lock on its folder. Its saves are not complete
    # yet, and it would not see new ones.
    descriptors = []
    resting = []
    try:
        for game in games:
            descriptor = os.open(game.folder, os.O_RDONLY)
            descriptors.append(descriptor)
            try:
                fcntl.flock(descriptor, fcntl.LOCK_EX | fcntl.LOCK_NB)
            except BlockingIOError:
                log(f"{game.title} runs, its saves come after it")
            else:
                resting.append(game)
        yield resting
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


def tell(repository: Repository, name: str) -> None:
    match = OTHER.fullmatch(name)
    title = match["title"] if match else name
    folder = repository.checkout / PLATFORM
    message = (
        f"Two devices have a new save. The other one is in {folder / name}. "
        f"To use it, delete the folder {title} there and give this one its name."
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
        games = found(config.games / PLATFORM)
        before = repository.others()
        for _ in range(ATTEMPTS):
            repository.git("fetch", "--quiet", "origin", seconds=TRANSFER_SECONDS)
            if repository.publish_edits() and repository.exchange(games):
                break
        else:
            raise SavesError("the other devices change the saves too often")
        repository.follow()
        for name in sorted(repository.others() - before):
            tell(repository, name)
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
    arguments = parser.parse_args(argv)
    return Config(
        games=arguments.games,
        remote=arguments.remote,
        device=arguments.device,
        left_out=arguments.left_out,
    )


def main(argv: list[str] | None = None) -> int:
    try:
        return 0 if sync(parse_arguments(argv)) else 1
    except (SavesError, OSError) as e:
        log(str(e))
        return 1


if __name__ == "__main__":
    sys.exit(main())
