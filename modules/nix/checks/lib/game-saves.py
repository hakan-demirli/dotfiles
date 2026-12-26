import contextlib
import fcntl
import os
import pathlib
import re
import shutil
import struct
import subprocess
import sys
import tempfile

program = os.environ["PROGRAM"]
left_out = os.environ["LEFT_OUT"]
git = shutil.which("git")

HADES = "Documents/Saved Games/Hades/Profile1.sav"
SECOND = "Documents/Saved Games/Hades/Profile2.sav"
OLD, NEW = 1_600_000_000_123_456_789, 1_700_000_000_987_654_321


def execute(*words, **options):
    result = subprocess.run(
        words, capture_output=True, text=True, timeout=60, check=False, **options
    )
    assert result.returncode == 0, result.stdout + result.stderr
    return result.stdout


def executable(path, body, interpreter=sys.executable):
    path.write_text(f"#!{interpreter}\n{body}")
    path.chmod(0o755)


class Forge:
    def __init__(self, root):
        self.path = root / "forge.git"
        execute(
            git, "init", "--quiet", "--bare", "--initial-branch=main", str(self.path)
        )

    def git(self, *words):
        return execute(git, "-C", str(self.path), "-c", "core.quotePath=false", *words)

    def files(self):
        return self.git("ls-tree", "-r", "--name-only", "main").splitlines()

    def show(self, path):
        return self.git("show", f"main:{path}")

    def commits(self):
        return int(self.git("rev-list", "--count", "main"))


class Device:
    def __init__(self, root, forge, name):
        self.name, self.forge = name, forge
        self.home = root / name
        self.games = self.home / "Desktop/Games"
        self.saves = self.games / "saves"
        self.told = self.home / "told"
        commands = self.home / "bin"
        commands.mkdir(parents=True)
        # The settings of the user must not change what the program does.
        (self.home / ".gitconfig").write_text(
            "[commit]\n\tgpgSign = true\n[core]\n\tautocrlf = true\n"
            f"\texcludesFile = {self.home}/ignore\n\thooksPath = {self.home}/hooks\n"
            "[init]\n\tdefaultBranch = other\n[rebase]\n\tautoStash = true\n"
        )
        (self.home / "ignore").write_text("*.sav\n")
        executable(
            commands / "notify-send",
            f"import sys\nopen({str(self.told)!r}, 'a').write(sys.argv[2] + '\\n')\n",
        )
        # Something can happen between the fetch and the push of a run, and the push can fail.
        self.meanwhile = self.home / "meanwhile"
        self.broken = self.home / "broken"
        executable(
            commands / "git",
            "push=\n"
            'for word; do [ "$word" != push ] || push=1; done\n'
            f"if [ -n \"$push\" ] && [ -e '{self.broken}' ]; then\n"
            "    echo 'fatal: the connection is gone' >&2\n"
            "    exit 1\n"
            "fi\n"
            f"if [ -n \"$push\" ] && [ -e '{self.meanwhile}' ]; then\n"
            f"    command=$(cat '{self.meanwhile}')\n"
            f"    rm '{self.meanwhile}'\n"
            '    sh -c "$command" || exit 1\n'
            "fi\n"
            f"exec '{git}' \"$@\"\n",
            interpreter="/bin/sh",
        )
        self.eden = self.home / ".local/share/eden"
        self.cards = self.home / ".config/ARMSX2/memcards"
        self.environment = os.environ | {
            "HOME": str(self.home),
            "XDG_RUNTIME_DIR": str(self.home / "run"),
            "PATH": f"{commands}:{os.environ['PATH']}",
        }

    def command(self, remote=None):
        return [
            sys.executable,
            program,
            f"--games={self.games}",
            f"--remote={remote or self.forge.path}",
            f"--device={self.name}",
            f"--left-out={left_out}",
            f"--eden={self.eden}",
            f"--cards={self.cards}",
        ]

    def sync(self, remote=None, success=True):
        result = subprocess.run(
            self.command(remote),
            env=self.environment,
            capture_output=True,
            text=True,
            timeout=60,
            check=False,
        )
        assert (result.returncode == 0) == success, result.stdout + result.stderr
        return result.stderr

    def folder(self, title):
        return self.games / "pc" / title

    def install(self, title, started=True):
        folder = self.folder(title)
        folder.mkdir(parents=True, exist_ok=True)
        (folder / "start.sh").write_text("#!/bin/sh\n")
        if started:
            self.users(title).mkdir(parents=True, exist_ok=True)
            with contextlib.suppress(FileExistsError):
                (self.users(title) / "emre").symlink_to("steamuser")

    def users(self, title):
        return self.folder(title) / "prefix/drive_c/users"

    def put(self, title, name, text, time=None, place="prefix/drive_c/users/steamuser"):
        file = self.folder(title) / place / name
        file.parent.mkdir(parents=True, exist_ok=True)
        file.write_text(text)
        if time is not None:
            os.utime(file, ns=(time, time))
        return file

    def get(self, title, name, place="prefix/drive_c/users/steamuser"):
        file = self.folder(title) / place / name
        return file.read_text() if file.is_file() else None

    def start_eden(self, low, high):
        # Eden makes its user when it starts for the first time.
        file = self.eden / "nand/system/save/8000000000000010/su/avators/profiles.dat"
        file.parent.mkdir(parents=True)
        file.write_bytes(bytes(16) + struct.pack("<QQ", low, high) + bytes(1584))
        self.switch = (
            self.eden / f"nand/user/save/0000000000000000/{high:016X}{low:016X}"
        )

    def rom(self, name, *files):
        # The start of an NSP file: the list of its files.
        names = b"".join(file.encode() + b"\0" for file in files)
        entries, start = b"", 0
        for file in files:
            entries += struct.pack("<QQII", 0, 0, start, 0)
            start += len(file) + 1
        rom = self.games / "switch" / name
        rom.parent.mkdir(parents=True, exist_ok=True)
        rom.write_bytes(
            struct.pack("<4sIII", b"PFS0", len(files), len(names), 0) + entries + names
        )

    def notices(self):
        text = self.told.read_text() if self.told.is_file() else ""
        self.told.unlink(missing_ok=True)
        return text.splitlines()

    def others(self, title):
        return [
            folder.name
            for folder in sorted((self.saves / "pc").iterdir())
            if folder.name.startswith(f"{title} (")
        ]


@contextlib.contextmanager
def subject(name):
    try:
        yield
    except BaseException:
        print(f"FAILED: {name}", file=sys.stderr)
        raise
    print(f"ok: {name}")


root = pathlib.Path(tempfile.mkdtemp()).resolve()
forge = Forge(root)
handheld = Device(root, forge, "handheld-0")
laptop = Device(root, forge, "laptop-1")

with subject("a device without games makes nothing"):
    handheld.sync()
    assert not (handheld.games / "pc").exists()

with subject("a session is saved, and nothing that is not a save"):
    handheld.install("Hades")
    handheld.put("Hades", HADES, "first run", OLD)
    handheld.put("Hades", SECOND, "other slot", NEW)
    handheld.put("Hades", "AppData/Local/dxvk/x.dxvk.bin", "cache")
    handheld.put("Hades", "Documents/Saved Games/Hades/Hades.log", "log")
    handheld.put("Hades", "AppData/Local/Hades/Saved/Config/Windows/Game.ini", "screen")
    large = handheld.put("Hades", "AppData/Local/Hades/replay.bin", "")
    os.truncate(large, 96 * 1024 * 1024)
    assert "saved Hades" in (output := handheld.sync())
    assert "replay.bin is too large" in output
    assert forge.files() == [
        "pc/Hades/.times",
        f"pc/Hades/steamuser/{HADES}",
        f"pc/Hades/steamuser/{SECOND}",
    ], forge.files()
    assert (
        forge.git("log", "-1", "--format=%an: %s").strip()
        == "handheld-0: Hades from handheld-0"
    )
    large.unlink()

with subject("without a change there is no commit"):
    before = forge.commits()
    handheld.sync()
    assert forge.commits() == before

with subject("another device gets the save, with its times, and keeps its own files"):
    laptop.install("Hades")
    laptop.put("Hades", "AppData/Local/dxvk/x.dxvk.bin", "cache of the laptop")
    assert "newer save" in laptop.sync()
    assert laptop.get("Hades", HADES) == "first run"
    assert laptop.get("Hades", "AppData/Local/dxvk/x.dxvk.bin") == "cache of the laptop"
    for name, time in ((HADES, OLD), (SECOND, NEW)):
        assert (laptop.users("Hades") / "steamuser" / name).stat().st_mtime_ns == time
    assert not (laptop.users("Hades") / ".times").exists()

with subject("the progress comes back, with a slot that the game deleted"):
    laptop.put("Hades", HADES, "second run")
    (laptop.users("Hades") / "steamuser" / SECOND).unlink()
    laptop.sync()
    handheld.sync()
    assert handheld.get("Hades", HADES) == "second run"
    assert handheld.get("Hades", SECOND) is None

with subject("a new prefix gets the saves back"):
    shutil.rmtree(handheld.folder("Hades") / "prefix")
    handheld.sync()
    assert handheld.get("Hades", HADES) == "second run"

with subject("an empty folder never replaces a save"):
    (handheld.users("Hades") / "steamuser" / HADES).unlink()
    handheld.sync()
    assert handheld.get("Hades", HADES) == "second run"
    assert forge.show(f"pc/Hades/steamuser/{HADES}") == "second run"

with subject("a game that did not start here yet gets its saves in the right place"):
    handheld.install("Tux Racer", started=False)
    handheld.put("Tux Racer", "etr/highscore", "240", place="home/config")
    handheld.put("Tux Racer", "etr/options.txt", "1080p", place="home/config")
    handheld.sync()
    laptop.install("Tux Racer", started=False)
    third = Device(root, forge, "laptop-0")
    third.install("Hades", started=False)
    laptop.sync()
    third.sync()
    assert laptop.get("Tux Racer", "etr/highscore", place="home/config") == "240"
    assert laptop.get("Tux Racer", "etr/options.txt", place="home/config") is None
    assert not (laptop.folder("Tux Racer") / "prefix").exists()
    assert third.get("Hades", HADES) == "second run"
    assert not (third.folder("Hades") / "home").exists()

with subject("without a connection the saves stay on the device"):
    handheld.put("Hades", HADES, "played on the train")
    before = forge.commits()
    assert "no connection" in handheld.sync(remote="http://127.0.0.1:9/game-saves")
    assert forge.commits() == before
    assert handheld.get("Hades", HADES) == "played on the train"

with subject("when two devices played, each keeps its save and both tell it"):
    laptop.put("Hades", HADES, "played at home")
    laptop.sync()
    assert not laptop.notices()
    assert "has two saves" in handheld.sync()
    assert handheld.get("Hades", HADES) == "played on the train"
    [other] = handheld.others("Hades")
    assert re.fullmatch(r"Hades \(laptop-1, \d\d \w{3} \d\d\.\d\d\)", other), other
    assert (
        handheld.saves / "pc" / other / "steamuser" / HADES
    ).read_text() == "played at home"
    assert handheld.notices() == ["Two saves of Hades"]
    laptop.sync()
    assert laptop.get("Hades", HADES) == "played at home"
    assert laptop.others("Hades") == [other]
    assert laptop.notices() == ["Two saves of Hades"]
    laptop.sync()
    assert not laptop.notices()

with subject("both devices can play on before the user chooses"):
    laptop.put("Hades", HADES, "played at home again")
    laptop.sync()
    handheld.sync()
    assert laptop.get("Hades", HADES) == "played at home again"
    assert handheld.get("Hades", HADES) == "played on the train"
    [other] = laptop.others("Hades")
    assert other.startswith("Hades (handheld-0, ")
    handheld.put("Hades", HADES, "played on the train again")
    handheld.sync()
    laptop.sync()
    assert laptop.get("Hades", HADES) == "played at home again"
    assert handheld.get("Hades", HADES) == "played on the train again"
    [other] = laptop.others("Hades")
    assert other.startswith("Hades (laptop-1, ")
    for device in (laptop, handheld):
        assert set(device.notices()) == {"Two saves of Hades"}

with subject("a device that is behind waits for the choice too"):
    third.sync()
    assert third.get("Hades", HADES) == "second run"
    assert third.others("Hades") == laptop.others("Hades")

with subject("the user chooses the other save with the names of the folders"):
    shutil.rmtree(laptop.saves / "pc/Hades")
    (laptop.saves / "pc" / other).rename(laptop.saves / "pc/Hades")
    laptop.sync()
    handheld.sync()
    third.notices()
    third.sync()
    for device in (laptop, handheld, third):
        assert device.get("Hades", HADES) == "played at home again", device.name
        assert device.others("Hades") == [], device.name
        assert not device.notices(), device.name

with subject("the user takes an old save from the history"):
    old = forge.git(
        "log", "--format=%H", "--diff-filter=A", "main", "--", "pc/Hades"
    ).split()[-1]
    laptop.put("Hades", "extra.sav", "from today")
    laptop.sync()
    execute(
        git, "-C", str(laptop.saves), "restore", f"--source={old}", "--", "pc/Hades"
    )
    laptop.sync()
    assert laptop.get("Hades", HADES) == "first run"
    assert laptop.get("Hades", SECOND) == "other slot"
    assert laptop.get("Hades", "extra.sav") is None
    handheld.sync()
    assert handheld.get("Hades", HADES) == "first run"

with subject("a change by hand and a session on another device at the same time"):
    (laptop.saves / "pc/Tux Racer/notes.txt").write_text("mine")
    handheld.put("Hades", HADES, "third run")
    handheld.sync()
    laptop.sync()
    assert laptop.get("Hades", HADES) == "third run"
    assert forge.show("pc/Tux Racer/notes.txt") == "mine"

with subject("a choice by hand and a session of the same game at the same time"):
    laptop.put("Hades", HADES, "laptop 1")
    laptop.sync()
    handheld.put("Hades", HADES, "handheld 1")
    handheld.sync()
    laptop.sync()
    [other] = laptop.others("Hades")
    shutil.rmtree(laptop.saves / "pc/Hades")
    (laptop.saves / "pc" / other).rename(laptop.saves / "pc/Hades")
    executable(laptop.saves / "mine.py", "")
    handheld.put("Hades", HADES, "handheld 2")
    handheld.sync()
    laptop.sync()
    handheld.sync()
    assert forge.show(f"pc/Hades/steamuser/{HADES}") == "laptop 1"
    assert forge.git("ls-tree", "main", "mine.py").startswith("100755 ")
    assert laptop.get("Hades", HADES) == "laptop 1"
    assert handheld.get("Hades", HADES) == "handheld 2"
    [other] = handheld.others("Hades")
    assert (
        handheld.saves / "pc" / other / "steamuser" / HADES
    ).read_text() == "handheld 2"
    shutil.rmtree(handheld.saves / "pc" / other)
    handheld.sync()
    laptop.sync()
    for device in (laptop, handheld):
        assert device.get("Hades", HADES) == "laptop 1", device.name
        assert device.others("Hades") == [], device.name
        device.notices()

with subject("a save that the user did not see gets a name of its own"):
    third.sync()
    laptop.put("Hades", HADES, "laptop 3")
    laptop.sync()
    handheld.put("Hades", HADES, "handheld 3")
    handheld.sync()
    third.sync()
    [other] = third.others("Hades")
    shutil.rmtree(handheld.saves / "pc" / other)
    handheld.sync()
    laptop.sync()
    laptop.put("Hades", HADES, "laptop 4")
    laptop.sync()
    shutil.rmtree(third.saves / "pc/Hades")
    (third.saves / "pc" / other).rename(third.saves / "pc/Hades")
    third.sync()
    assert forge.show(f"pc/Hades/steamuser/{HADES}") == "laptop 3"
    [other] = third.others("Hades")
    assert (third.saves / "pc" / other / "steamuser" / HADES).read_text() == "laptop 4"
    shutil.rmtree(third.saves / "pc" / other)
    for device in (third, laptop, handheld):
        device.sync()
        assert device.get("Hades", HADES) == "laptop 3", device.name
        device.notices()

with subject("the saves of a game that runs come after it"):
    lock = os.open(handheld.folder("Hades"), os.O_RDONLY)
    fcntl.flock(lock, fcntl.LOCK_SH)
    handheld.put("Hades", HADES, "half written")
    assert "Hades runs" in handheld.sync()
    assert forge.show(f"pc/Hades/steamuser/{HADES}") == "laptop 3"
    os.close(lock)
    handheld.put("Hades", HADES, "fourth run")
    handheld.sync()
    assert forge.show(f"pc/Hades/steamuser/{HADES}") == "fourth run"

with subject("a deleted game keeps its saves"):
    shutil.rmtree(handheld.folder("Hades"))
    handheld.sync()
    assert forge.show(f"pc/Hades/steamuser/{HADES}") == "fourth run"
    assert (handheld.saves / "pc/Hades/steamuser" / HADES).is_file()

with subject("a game with a new name keeps its saves"):
    laptop.sync()
    laptop.folder("Hades").rename(laptop.folder("Hades I"))
    laptop.sync()
    assert laptop.get("Hades I", HADES) == "fourth run"
    assert forge.show(f"pc/Hades I/steamuser/{HADES}") == "fourth run"

with subject("a folder that is gone from the repository takes no save from a game"):
    shutil.rmtree(laptop.saves / "pc/Hades I")
    laptop.sync()
    assert laptop.get("Hades I", HADES) == "fourth run"
    assert forge.show(f"pc/Hades I/steamuser/{HADES}") == "fourth run"

with subject("two devices push at the same moment, and a title has odd signs"):
    odd = "Baldur's Gate [x] *? 悪魔城 🦇"
    handheld.install(odd)
    handheld.put(odd, "a [b] *.sav", "odd")
    laptop.install("Disco Elysium")
    laptop.put("Disco Elysium", "save.dat", "disco")
    laptop.meanwhile.write_text(" ".join(f"'{word}'" for word in handheld.command()))
    assert laptop.sync().count("saved Disco Elysium") == 2
    assert forge.show("pc/Disco Elysium/steamuser/save.dat") == "disco"
    assert f"pc/{odd}/steamuser/a [b] *.sav" in forge.files()
    laptop.install(odd, started=False)
    laptop.sync()
    assert laptop.get(odd, "a [b] *.sav") == "odd"

with subject("a new save stays when its push comes too late or fails"):
    laptop.put("Disco Elysium", "save.dat", "disco 2")
    handheld.put(odd, "a [b] *.sav", "odd 2")
    laptop.meanwhile.write_text(" ".join(f"'{word}'" for word in handheld.command()))
    assert laptop.sync().count("saved Disco Elysium") == 2
    assert laptop.get("Disco Elysium", "save.dat") == "disco 2"
    assert forge.show("pc/Disco Elysium/steamuser/save.dat") == "disco 2"
    laptop.put("Disco Elysium", "save.dat", "disco 3")
    laptop.broken.touch()
    assert "connection is gone" in laptop.sync(success=False)
    laptop.broken.unlink()
    assert forge.show("pc/Disco Elysium/steamuser/save.dat") == "disco 2"
    laptop.sync()
    assert laptop.get("Disco Elysium", "save.dat") == "disco 3"
    assert forge.show("pc/Disco Elysium/steamuser/save.dat") == "disco 3"

with subject("a title that is a pattern changes no other game"):
    for device, title in ((handheld, "Quake"), (laptop, "Q*")):
        device.install(title)
        device.put(title, "save.dat", title)
        device.sync()
    laptop.put("Q*", "save.dat", "again")
    laptop.sync()
    assert forge.show("pc/Q*/steamuser/save.dat") == "again"
    assert forge.show("pc/Quake/steamuser/save.dat") == "Quake"

with subject("the Windows and the native version of a game do not mix"):
    laptop.install("Blasphemous")
    laptop.put("Blasphemous", "slot1", "windows")
    laptop.sync()
    handheld.install("Blasphemous", started=False)
    handheld.put("Blasphemous", "unity3d/slot1", "native", place="home/config")
    assert "for another system" in handheld.sync(success=False)
    assert handheld.get("Blasphemous", "unity3d/slot1", place="home/config") == "native"
    assert forge.show("pc/Blasphemous/steamuser/slot1") == "windows"
    shutil.rmtree(handheld.folder("Blasphemous"))

with subject("a game that fails does not hold back the other games"):
    secret = laptop.put("Blasphemous", "slot2", "secret")
    secret.chmod(0)
    laptop.put("Quake III", "save.dat", "one")
    laptop.install("Quake III")
    assert "cannot exchange the saves of Blasphemous" in laptop.sync(success=False)
    assert forge.show("pc/Quake III/steamuser/save.dat") == "one"
    secret.chmod(0o600)
    laptop.sync()
    assert forge.show("pc/Blasphemous/steamuser/slot2") == "secret"

with subject("a Switch game has the name of its file, and another user on each device"):
    persona = "010062B01525C000"
    handheld.start_eden(0x909459D379E6657B, 0x5D9BF7671E487C4F)
    assert handheld.switch.name == "5D9BF7671E487C4F909459D379E6657B"
    handheld.rom(
        "Persona 4 Golden.nsp",
        "aa.nca",
        "010062b01525c8000000000000000012.tik",
        "010062b01525c0000000000000000011.tik",
    )
    handheld.rom("Broken.nsp")
    (handheld.games / "switch/Not a game.nsp").write_bytes(b"PFS0" + bytes([255] * 40))
    slot = handheld.switch / persona / "system.bin"
    slot.parent.mkdir(parents=True)
    slot.write_text("day 1")
    os.utime(slot, ns=(OLD, OLD))
    handheld.sync()
    assert forge.show("switch/Persona 4 Golden/system.bin") == "day 1"
    laptop.sync()
    assert not laptop.eden.exists()
    laptop.start_eden(3, 7)
    laptop.sync()
    copy = laptop.switch / persona / "system.bin"
    assert copy.read_text() == "day 1"
    assert copy.stat().st_mtime_ns == OLD
    assert sorted(file.name for file in copy.parent.iterdir()) == [
        ".saves-base",
        "system.bin",
    ]
    copy.write_text("day 2")
    laptop.sync()
    handheld.sync()
    assert slot.read_text() == "day 2"

with subject("the user can give a Switch game another name"):
    folder = handheld.saves / "switch/Persona 4 Golden"
    folder.rename(folder.with_name("P4G"))
    handheld.sync()
    slot.write_text("day 3")
    handheld.sync()
    laptop.sync()
    assert copy.read_text() == "day 3"
    assert {
        file.split("/")[1] for file in forge.files() if file.startswith("switch/")
    } == {"P4G"}

with subject("a Switch game without a file has its number, and two saves of it stay"):
    unknown = "0100000000010000"
    for device, text in ((handheld, "here"), (laptop, "there")):
        file = device.switch / unknown / "save"
        file.parent.mkdir(parents=True)
        file.write_text(text)
        device.sync()
    assert forge.show(f"switch/{unknown}/save") == "there"
    [other] = [path for path in (laptop.saves / "switch").iterdir() if "(" in path.name]
    assert (other / "save").read_text() == "here"
    assert laptop.notices() == [f"Two saves of {unknown}"]

with subject("the saves of an emulator that runs come after it"):
    lock = os.open(handheld.home / "run/game-saves/switch", os.O_RDONLY)
    fcntl.flock(lock, fcntl.LOCK_SH)
    slot.write_text("half written")
    handheld.put("Hades II", "save.dat", "II")
    handheld.install("Hades II")
    assert handheld.sync().count("switch runs") == 1
    assert forge.show("switch/P4G/system.bin") == "day 3"
    assert forge.show("pc/Hades II/steamuser/save.dat") == "II"
    os.close(lock)
    handheld.sync()
    assert forge.show("switch/P4G/system.bin") == "half written"

with subject("the memory cards of the PS2 games go to devices with the emulator"):
    handheld.cards.mkdir(parents=True)
    (handheld.cards / "Mcd001.ps2").write_text("card")
    handheld.sync()
    laptop.sync()
    assert not laptop.cards.exists()
    laptop.cards.mkdir(parents=True)
    laptop.sync()
    assert (laptop.cards / "Mcd001.ps2").read_text() == "card"

with subject("a repository that refuses is an error"):
    laptop.sync(remote=str(root / "missing.git"), success=False)

shutil.rmtree(root)
