#!/usr/bin/env python3

import argparse
import fcntl
import json
import os
import secrets
import subprocess
import sys
import time
from collections import defaultdict
from collections.abc import Iterator
from contextlib import contextmanager, suppress
from dataclasses import dataclass
from pathlib import Path
from typing import Any

RUNTIME_DIR = Path(os.environ.get("XDG_RUNTIME_DIR", f"/run/user/{os.getuid()}"))
STATE_DIR = Path(os.environ.get("GAME_PAUSE_STATE_DIR", RUNTIME_DIR / "game-pause"))
STATE_FILE = STATE_DIR / "state.json"
LOCK_FILE = STATE_DIR.with_name(f"{STATE_DIR.name}.lock")

CGROUP_ROOT = Path("/sys/fs/cgroup")
APP_SLICE_CGROUP = (
    f"/user.slice/user-{os.getuid()}.slice/user@{os.getuid()}.service/app.slice"
)
SYSTEMD = ("org.freedesktop.systemd1", "/org/freedesktop/systemd1")
MANAGER = "org.freedesktop.systemd1.Manager"
FROZEN_STATES = frozenset({"freezing", "frozen"})
DEAD_STATES = frozenset({"X", "Z"})
ACTIVATION_TIMEOUT_SECONDS = 5.0
ADOPTION_ROUNDS = 100
COMMANDS = ("toggle", "pause", "resume", "status")


class GamePauseError(RuntimeError):
    pass


@dataclass(frozen=True)
class Window:
    address: str
    pid: int
    title: str


@dataclass(frozen=True)
class Unit:
    name: str
    cgroup: str


@dataclass(frozen=True)
class Pause:
    unit: str
    title: str


def parse_args() -> argparse.Namespace:
    parser = argparse.ArgumentParser(
        prog="game_pause.py",
        description="Freeze and thaw the app of the focused Hyprland window.",
    )
    parser.add_argument("command", nargs="?", default="toggle", choices=COMMANDS)
    return parser.parse_args()


def run(*command: str) -> str:
    try:
        result = subprocess.run(
            command, check=False, capture_output=True, text=True, timeout=10
        )
    except (FileNotFoundError, subprocess.TimeoutExpired) as e:
        raise GamePauseError(f"{command[0]} failed: {e}") from e

    if result.returncode != 0:
        detail = result.stderr.strip() or result.stdout.strip()
        raise GamePauseError(
            f"{' '.join(command)} failed: {detail or f'exit status {result.returncode}'}"
        )
    return result.stdout.strip()


def hyprctl_json(*args: str) -> Any:
    output = run("hyprctl", "-j", *args)
    try:
        return json.loads(output)
    except json.JSONDecodeError as e:
        raise GamePauseError(
            f"hyprctl -j {' '.join(args)} returned invalid JSON"
        ) from e


def notify(summary: str, body: str = "") -> None:
    with suppress(FileNotFoundError, subprocess.TimeoutExpired):
        subprocess.run(
            [
                "notify-send",
                "-a",
                "game-pause",
                "-t",
                "2000",
                "-h",
                "string:x-canonical-private-synchronous:game-pause",
                summary,
                body,
            ],
            check=False,
            capture_output=True,
            timeout=5,
        )


def focused_window() -> Window | None:
    window = hyprctl_json("activewindow")
    if not isinstance(window, dict) or int(window.get("pid", 0)) <= 0:
        return None
    return Window(
        address=str(window.get("address", "")),
        pid=int(window["pid"]),
        title=str(window.get("title") or "game"),
    )


def other_window_pids(focused: Window) -> set[int]:
    clients = hyprctl_json("clients")
    if not isinstance(clients, list):
        raise GamePauseError("hyprctl clients JSON is not a list")
    return {
        int(client.get("pid", 0))
        for client in clients
        if int(client.get("pid", 0)) > 0 and client.get("address") != focused.address
    }


def compositor_pid() -> int | None:
    signature = os.environ.get("HYPRLAND_INSTANCE_SIGNATURE")
    try:
        instances = hyprctl_json("instances")
    except GamePauseError:
        return None
    if not isinstance(instances, list):
        return None
    return next(
        (
            int(instance["pid"])
            for instance in instances
            if instance.get("instance") == signature and "pid" in instance
        ),
        None,
    )


def unit_properties(unit: str) -> dict[str, str]:
    output = run(
        "systemctl",
        "--user",
        "show",
        "--property=LoadState",
        "--property=ActiveState",
        "--property=FreezerState",
        "--property=ControlGroup",
        unit,
    )
    return dict(line.split("=", 1) for line in output.splitlines() if "=" in line)


def busctl_manager(method: str, signature: str, *args: str) -> None:
    run("busctl", "--user", "call", *SYSTEMD, MANAGER, method, signature, *args)


def process_parents() -> dict[int, int]:
    parents = {}
    for entry in Path("/proc").iterdir():
        if not entry.name.isdigit():
            continue
        try:
            stat = (entry / "stat").read_text()
        except OSError:
            continue
        state, parent = stat.rsplit(")", 1)[1].split()[:2]
        if state not in DEAD_STATES:
            parents[int(entry.name)] = int(parent)
    return parents


def descendants(roots: set[int], parents: dict[int, int]) -> set[int]:
    children = defaultdict(list)
    for pid, parent in parents.items():
        children[parent].append(pid)

    found = {pid for pid in roots if pid in parents}
    queue = list(found)
    while queue:
        for child in children[queue.pop()]:
            if child not in found:
                found.add(child)
                queue.append(child)
    return found


def process_cgroup(pid: int) -> str:
    try:
        lines = Path(f"/proc/{pid}/cgroup").read_text().splitlines()
    except OSError as e:
        raise GamePauseError(f"cannot read the cgroup of process {pid}: {e}") from e
    for line in lines:
        if line.startswith("0::"):
            return line[3:]
    raise GamePauseError(f"process {pid} is not in a cgroup v2 hierarchy")


def app_unit(pid: int) -> Unit | None:
    cgroup = process_cgroup(pid)
    if not cgroup.startswith(f"{APP_SLICE_CGROUP}/"):
        return None

    path = APP_SLICE_CGROUP
    for component in cgroup.removeprefix(f"{APP_SLICE_CGROUP}/").split("/"):
        path = f"{path}/{component}"
        if component.endswith(".slice"):
            continue
        if component.endswith((".scope", ".service")):
            return Unit(name=component, cgroup=path)
        return None
    return None


def cgroup_pids(cgroup: str) -> set[int]:
    pids = set()
    for procs in (CGROUP_ROOT / cgroup.lstrip("/")).rglob("cgroup.procs"):
        try:
            pids.update(int(pid) for pid in procs.read_text().split())
        except OSError:
            continue
    return pids


def wait_until_active(unit: str) -> Unit:
    deadline = time.monotonic() + ACTIVATION_TIMEOUT_SECONDS
    while True:
        properties = unit_properties(unit)
        if properties.get("ActiveState") == "active" and properties.get("ControlGroup"):
            return Unit(name=unit, cgroup=properties["ControlGroup"])
        if time.monotonic() > deadline:
            raise GamePauseError(f"{unit} did not start")
        time.sleep(0.02)


def freeze(unit: str) -> None:
    run("systemctl", "--user", "freeze", unit)


def thaw(unit: str) -> None:
    run("systemctl", "--user", "thaw", unit)


def adopt_and_freeze(window: Window, protected: set[int]) -> str:
    name = f"app-gamepause-{window.pid}-{secrets.token_hex(4)}.scope"
    busctl_manager(
        "StartTransientUnit",
        "ssa(sv)a(sa(sv))",
        name,
        "fail",
        "4",
        "PIDs",
        "au",
        "1",
        str(window.pid),
        "Delegate",
        "b",
        "true",
        "Slice",
        "s",
        "app.slice",
        "Description",
        "s",
        window.title,
        "0",
    )
    unit = wait_until_active(name)
    freeze(name)
    try:
        freeze_descendants(unit, protected)
    except GamePauseError:
        thaw(name)
        raise
    return name


def freeze_descendants(unit: Unit, protected: set[int]) -> None:
    for _ in range(ADOPTION_ROUNDS):
        members = cgroup_pids(unit.cgroup)
        outside = descendants(members, process_parents()) - members - protected
        if not outside:
            return
        for pid in sorted(outside):
            try:
                busctl_manager(
                    "AttachProcessesToUnit", "ssau", unit.name, "", "1", str(pid)
                )
            except GamePauseError:
                if Path(f"/proc/{pid}").exists():
                    raise
    raise GamePauseError(f"processes kept starting outside the frozen {unit.name}")


def freeze_focused_app(window: Window) -> str:
    compositor = compositor_pid()
    protected = {os.getpid(), os.getppid()}
    if compositor is not None:
        protected.add(compositor)

    unit = app_unit(window.pid)
    if unit is not None:
        members = cgroup_pids(unit.cgroup)
        tree = descendants({window.pid}, process_parents())
        foreign = (other_window_pids(window) | protected) - tree
        if not members & foreign:
            freeze(unit.name)
            return unit.name

    return adopt_and_freeze(window, protected)


def read_state() -> Pause | None:
    try:
        value = json.loads(STATE_FILE.read_text())
        return Pause(unit=str(value["unit"]), title=str(value["title"]))
    except FileNotFoundError:
        return None
    except (OSError, ValueError, KeyError, TypeError):
        STATE_FILE.unlink(missing_ok=True)
        return None


def write_state(pause: Pause) -> None:
    STATE_DIR.mkdir(parents=True, exist_ok=True)
    temporary = STATE_FILE.with_name(f".{STATE_FILE.name}.{os.getpid()}.tmp")
    try:
        temporary.write_text(json.dumps({"unit": pause.unit, "title": pause.title}))
        os.replace(temporary, STATE_FILE)
    finally:
        temporary.unlink(missing_ok=True)


def current_pause() -> Pause | None:
    pause = read_state()
    if pause is None:
        return None
    properties = unit_properties(pause.unit)
    if (
        properties.get("LoadState") == "loaded"
        and properties.get("FreezerState") in FROZEN_STATES
    ):
        return pause
    STATE_FILE.unlink(missing_ok=True)
    return None


def pause() -> None:
    if current_pause() is not None:
        return

    window = focused_window()
    if window is None:
        notify("Nothing to pause", "No window has focus")
        return

    unit = freeze_focused_app(window)
    write_state(Pause(unit=unit, title=window.title))
    notify("Paused", window.title)


def resume() -> None:
    paused = current_pause()
    if paused is None:
        return

    try:
        thaw(paused.unit)
    except GamePauseError:
        if unit_properties(paused.unit).get("FreezerState") in FROZEN_STATES:
            raise
    STATE_FILE.unlink(missing_ok=True)
    notify("Resumed", paused.title)


def toggle() -> None:
    if current_pause() is not None:
        resume()
    else:
        pause()


def status() -> None:
    paused = current_pause()
    if paused is None:
        print(json.dumps({"paused": False}))
        return
    print(json.dumps({"paused": True, "title": paused.title, "unit": paused.unit}))


@contextmanager
def exclusive() -> Iterator[None]:
    LOCK_FILE.parent.mkdir(parents=True, exist_ok=True)
    with LOCK_FILE.open("a+") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        yield


def main() -> int:
    command = parse_args().command
    actions = {
        "toggle": toggle,
        "pause": pause,
        "resume": resume,
        "status": status,
    }
    try:
        with exclusive():
            actions[command]()
    except GamePauseError as e:
        print(f"game_pause.py: {e}", file=sys.stderr)
        notify("Game pause failed", str(e))
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
