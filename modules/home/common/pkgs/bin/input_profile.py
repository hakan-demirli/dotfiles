#!/usr/bin/env python3

import argparse
import asyncio
import ctypes
import json
import os
import signal
import sys
from collections.abc import Coroutine
from dataclasses import dataclass
from pathlib import Path
from typing import Any

from dbus_fast import BusType, DBusError, Message, MessageType
from dbus_fast.aio import MessageBus, ProxyInterface

PROGRAM = "input-profile"

PROFILE_DIRECTORY = Path(
    os.environ.get("INPUT_PROFILE_DIRECTORY", "/etc/inputplumber/profiles.d")
)
STATE_DIRECTORY = (
    Path(os.environ.get("XDG_STATE_HOME", Path.home() / ".local" / "state")) / PROGRAM
)
SELECTION_FILE = STATE_DIRECTORY / "selected"
APP_SELECTIONS_FILE = STATE_DIRECTORY / "apps.json"

RUNTIME_DIRECTORY = (
    Path(os.environ.get("XDG_RUNTIME_DIR", f"/run/user/{os.getuid()}")) / PROGRAM
)
HOLD_FILE = RUNTIME_DIRECTORY / "hold"
FOCUS_FILE = RUNTIME_DIRECTORY / "focus"
GUIDE_CHORD = ["Gamepad:Button:Guide"]
PR_SET_PDEATHSIG = 1

INPUTPLUMBER_SERVICE = "org.shadowblip.InputPlumber"
INPUTPLUMBER_ROOT = "/org/shadowblip/InputPlumber"
COMPOSITE_DEVICE_INTERFACE = "org.shadowblip.Input.CompositeDevice"
MANAGER_PATH = f"{INPUTPLUMBER_ROOT}/Manager"
MANAGER_INTERFACE = "org.shadowblip.InputManager"
OBJECT_MANAGER_INTERFACE = "org.freedesktop.DBus.ObjectManager"
DBUS_SERVICE = "org.freedesktop.DBus"
DBUS_PATH = "/org/freedesktop/DBus"
SIGNAL_MATCHES = (
    f"type='signal',sender='{INPUTPLUMBER_SERVICE}',"
    f"interface='{OBJECT_MANAGER_INTERFACE}',member='InterfacesAdded'",
    f"type='signal',sender='{DBUS_SERVICE}',interface='{DBUS_SERVICE}',"
    f"member='NameOwnerChanged',arg0='{INPUTPLUMBER_SERVICE}'",
)
LOAD_ATTEMPTS = 5
LOAD_RETRY_SECONDS = 0.5


class ProfileError(RuntimeError):
    pass


@dataclass(frozen=True)
class Profile:
    id: str
    name: str
    description: str
    selectable: bool

    @property
    def path(self) -> str:
        return str(PROFILE_DIRECTORY / f"{self.id}.yaml")


def log(message: str) -> None:
    print(f"{PROGRAM}: {message}", file=sys.stderr, flush=True)


def catalog() -> tuple[Profile, ...]:
    index = PROFILE_DIRECTORY / "index.json"
    try:
        entries = json.loads(index.read_text())
        profiles = tuple(
            Profile(
                id=str(entry["id"]),
                name=str(entry["name"]),
                description=str(entry["description"]),
                selectable=bool(entry["selectable"]),
            )
            for entry in entries
        )
    except (OSError, ValueError, KeyError, TypeError) as e:
        raise ProfileError(f"cannot read {index}: {e}") from e
    if not any(profile.selectable for profile in profiles):
        raise ProfileError(f"{index} lists no selectable profile")
    return profiles


def selectable(profiles: tuple[Profile, ...]) -> tuple[Profile, ...]:
    return tuple(profile for profile in profiles if profile.selectable)


def find(profiles: tuple[Profile, ...], profile_id: str) -> Profile:
    for profile in profiles:
        if profile.id == profile_id:
            return profile
    known = ", ".join(profile.id for profile in profiles)
    raise ProfileError(f"unknown profile {profile_id!r}; known profiles: {known}")


def selected(profiles: tuple[Profile, ...]) -> Profile:
    choices = selectable(profiles)
    try:
        return find(choices, SELECTION_FILE.read_text().strip())
    except (OSError, ProfileError):
        return choices[0]


def process_start(pid: int) -> str | None:
    try:
        stat = Path(f"/proc/{pid}/stat").read_text()
    except OSError:
        return None
    return stat.rsplit(")", 1)[1].split()[19]


def hold_record(profile: Profile) -> str:
    return f"{os.getpid()} {process_start(os.getpid())} {profile.id}\n"


def held(profiles: tuple[Profile, ...]) -> Profile | None:
    try:
        pid, start, profile_id = HOLD_FILE.read_text().split()
        profile = find(profiles, profile_id)
    except (OSError, ValueError, ProfileError):
        return None
    return profile if process_start(int(pid)) == start else None


@dataclass(frozen=True)
class Front:
    # The app in front, and the profile that it has until the user selects one for it.
    app: str | None = None
    default: str | None = None


def front() -> Front:
    try:
        app, _, default = FOCUS_FILE.read_text().strip().partition("\n")
    except OSError:
        return Front()
    return Front(app or None, default or None)


def app_selections() -> dict[str, str]:
    try:
        entries = json.loads(APP_SELECTIONS_FILE.read_text())
    except (OSError, ValueError):
        return {}
    if not isinstance(entries, dict):
        return {}
    return {str(app): str(profile) for app, profile in entries.items()}


def app_selected(profiles: tuple[Profile, ...], front: Front) -> Profile | None:
    if front.app is None:
        return None
    choice = app_selections().get(front.app, front.default)
    if choice is None:
        return None
    try:
        return find(selectable(profiles), choice)
    except ProfileError:
        return None


def effective(profiles: tuple[Profile, ...]) -> Profile:
    return held(profiles) or app_selected(profiles, front()) or selected(profiles)


def write_atomically(path: Path, text: str) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    temporary = path.with_name(f".{path.name}.{os.getpid()}.tmp")
    try:
        temporary.write_text(text)
        os.replace(temporary, path)
    finally:
        temporary.unlink(missing_ok=True)


def remember(profile: Profile) -> None:
    write_atomically(SELECTION_FILE, f"{profile.id}\n")


def remember_app(app: str, profile: Profile) -> None:
    entries = app_selections()
    entries[app] = profile.id
    write_atomically(
        APP_SELECTIONS_FILE, json.dumps(entries, indent=2, sort_keys=True) + "\n"
    )


class InputPlumber:
    def __init__(self, bus: MessageBus) -> None:
        self.bus = bus

    @classmethod
    async def connect(cls) -> "InputPlumber":
        return cls(await MessageBus(bus_type=BusType.SYSTEM).connect())

    def disconnect(self) -> None:
        self.bus.disconnect()

    async def _interface(
        self, path: str, name: str, service: str = INPUTPLUMBER_SERVICE
    ) -> ProxyInterface:
        introspection = await self.bus.introspect(service, path)
        return self.bus.get_proxy_object(service, path, introspection).get_interface(
            name
        )

    async def running(self) -> bool:
        dbus = await self._interface(DBUS_PATH, DBUS_SERVICE, service=DBUS_SERVICE)
        return await dbus.call_name_has_owner(INPUTPLUMBER_SERVICE)

    async def devices(self) -> list[str]:
        if not await self.running():
            return []
        manager = await self._interface(INPUTPLUMBER_ROOT, OBJECT_MANAGER_INTERFACE)
        objects = await manager.call_get_managed_objects()
        return sorted(
            path
            for path, interfaces in objects.items()
            if COMPOSITE_DEVICE_INTERFACE in interfaces
        )

    async def loaded(self, device: str) -> str:
        interface = await self._interface(device, COMPOSITE_DEVICE_INTERFACE)
        return await interface.get_profile_path()

    async def load(self, device: str, profile: Profile) -> None:
        interface = await self._interface(device, COMPOSITE_DEVICE_INTERFACE)
        # Loading a profile resets the input state of the device, so a
        # profile that is already in place stays as it is.
        if await interface.get_profile_path() != profile.path:
            await interface.call_load_profile_path(profile.path)

    async def press(self, device: str, chord: list[str]) -> None:
        interface = await self._interface(device, COMPOSITE_DEVICE_INTERFACE)
        await interface.call_send_button_chord(chord)

    async def low_latency(self) -> bool | None:
        manager = await self._interface(MANAGER_PATH, MANAGER_INTERFACE)
        getter = getattr(manager, "get_low_latency", None)
        return None if getter is None else await getter()

    async def set_low_latency(self, enabled: bool) -> None:
        manager = await self._interface(MANAGER_PATH, MANAGER_INTERFACE)
        setter = getattr(manager, "set_low_latency", None)
        if setter is None:
            raise ProfileError("InputPlumber has no low latency mode")
        await setter(enabled)


async def load_selection(plumber: InputPlumber, device: str, attempts: int) -> None:
    for attempt in range(attempts):
        if attempt:
            await asyncio.sleep(LOAD_RETRY_SECONDS)
        profile = effective(catalog())
        try:
            await plumber.load(device, profile)
        except DBusError as e:
            log(f"cannot load {profile.id} into {device}: {e.text}")
            continue
        if effective(catalog()) == profile:
            log(f"loaded {profile.id} into {device}")
            return
    raise ProfileError(f"cannot load the selected profile into {device}")


async def load_everywhere(plumber: InputPlumber, attempts: int) -> list[str]:
    failures = []
    for device in await plumber.devices():
        try:
            await load_selection(plumber, device, attempts)
        except ProfileError as e:
            failures.append(str(e))
    return failures


async def status() -> dict[str, Any]:
    profiles = catalog()
    choice = selected(profiles)
    hold = held(profiles)
    in_front = front()
    app_choice = app_selected(profiles, in_front)
    applied = False
    low_latency = None
    try:
        plumber = await InputPlumber.connect()
    except (DBusError, OSError):
        plumber = None
    if plumber is not None:
        try:
            try:
                devices = await plumber.devices()
                applied = bool(devices) and all(
                    [
                        await plumber.loaded(device)
                        == (hold or app_choice or choice).path
                        for device in devices
                    ]
                )
            except DBusError:
                applied = False
            try:
                if await plumber.running():
                    low_latency = await plumber.low_latency()
            except DBusError:
                low_latency = None
        finally:
            plumber.disconnect()
    return {
        "selected": choice.id,
        "app": in_front.app,
        "app_selected": app_choice.id if app_choice else None,
        "held": hold.id if hold else None,
        "applied": applied,
        "low_latency": low_latency,
        "profiles": [
            {"id": profile.id, "name": profile.name, "description": profile.description}
            for profile in selectable(profiles)
        ],
    }


async def set_low_latency(enabled: bool) -> None:
    plumber = await InputPlumber.connect()
    try:
        await plumber.set_low_latency(enabled)
    finally:
        plumber.disconnect()


async def select(profile_id: str, app: str | None) -> None:
    profile = find(selectable(catalog()), profile_id)
    if app is None:
        remember(profile)
    else:
        remember_app(app, profile)
    plumber = await InputPlumber.connect()
    try:
        failures = await load_everywhere(plumber, attempts=1)
    finally:
        plumber.disconnect()
    if failures:
        raise ProfileError("; ".join(failures))


async def focus(app: str | None, default: str | None) -> None:
    if app is None:
        FOCUS_FILE.unlink(missing_ok=True)
    else:
        write_atomically(FOCUS_FILE, f"{app}\n{default or ''}\n")
    await apply()


async def guide() -> None:
    plumber = await InputPlumber.connect()
    try:
        devices = await plumber.devices()
        if not devices:
            raise ProfileError("no gamepad to press Guide on")
        for device in devices:
            await plumber.press(device, GUIDE_CHORD)
    finally:
        plumber.disconnect()


async def apply() -> None:
    plumber = await InputPlumber.connect()
    try:
        failures = await load_everywhere(plumber, attempts=1)
    finally:
        plumber.disconnect()
    if failures:
        raise ProfileError("; ".join(failures))


def release_hold(record: str) -> None:
    try:
        if HOLD_FILE.read_text() == record:
            HOLD_FILE.unlink()
    except FileNotFoundError:
        pass


async def hold(profile_id: str) -> None:
    profile = find(catalog(), profile_id)
    parent = os.getppid()
    libc = ctypes.CDLL(None, use_errno=True)
    if libc.prctl(PR_SET_PDEATHSIG, signal.SIGTERM, 0, 0, 0) != 0:
        error = os.strerror(ctypes.get_errno())
        raise ProfileError(f"cannot follow the parent process: {error}")

    loop = asyncio.get_running_loop()
    stopped = loop.create_future()

    def on_signal() -> None:
        if not stopped.done():
            stopped.set_result(None)

    for number in (signal.SIGINT, signal.SIGTERM, signal.SIGHUP):
        loop.add_signal_handler(number, on_signal)
    if os.getppid() != parent:
        return

    record = hold_record(profile)
    write_atomically(HOLD_FILE, record)
    plumber = await InputPlumber.connect()
    try:
        for failure in await load_everywhere(plumber, attempts=1):
            log(failure)
        await stopped
    finally:
        release_hold(record)
        for failure in await load_everywhere(plumber, attempts=1):
            log(failure)
        plumber.disconnect()


async def daemon() -> None:
    catalog()
    plumber = await InputPlumber.connect()
    tasks: set[asyncio.Task[None]] = set()

    def spawn(work: Coroutine[Any, Any, None]) -> None:
        task = asyncio.create_task(work)
        tasks.add(task)
        task.add_done_callback(tasks.discard)

    async def load_device(device: str) -> None:
        try:
            await load_selection(plumber, device, LOAD_ATTEMPTS)
        except ProfileError as e:
            log(str(e))

    async def load_all() -> None:
        for failure in await load_everywhere(plumber, LOAD_ATTEMPTS):
            log(failure)

    def on_message(message: Message) -> None:
        if message.message_type != MessageType.SIGNAL:
            return
        if message.member == "InterfacesAdded":
            device, interfaces = message.body
            if COMPOSITE_DEVICE_INTERFACE in interfaces:
                spawn(load_device(device))
        elif message.member == "NameOwnerChanged" and message.body[2]:
            spawn(load_all())

    plumber.bus.add_message_handler(on_message)
    for rule in SIGNAL_MATCHES:
        reply = await plumber.bus.call(
            Message(
                destination=DBUS_SERVICE,
                path=DBUS_PATH,
                interface=DBUS_SERVICE,
                member="AddMatch",
                signature="s",
                body=[rule],
            )
        )
        if reply is None or reply.message_type == MessageType.ERROR:
            raise ProfileError(f"cannot watch InputPlumber: {rule}")

    loop = asyncio.get_running_loop()
    stopped = loop.create_future()

    def on_signal() -> None:
        if not stopped.done():
            stopped.set_result(None)

    for number in (signal.SIGINT, signal.SIGTERM):
        loop.add_signal_handler(number, on_signal)

    await load_all()
    try:
        await stopped
    finally:
        for task in tuple(tasks):
            task.cancel()
        plumber.disconnect()


def parse_arguments(argv: list[str] | None) -> argparse.Namespace:
    parser = argparse.ArgumentParser(
        prog=PROGRAM,
        description="Select the InputPlumber profile of the gamepads.",
    )
    commands = parser.add_subparsers(dest="command", required=True)
    commands.add_parser("json", help="print the profiles and the selection as JSON")
    commands.add_parser("apply", help="load the selected profile into every gamepad")
    commands.add_parser(
        "daemon", help="load the selected profile into every gamepad that appears"
    )
    choose = commands.add_parser("set", help="select a profile and load it")
    choose.add_argument("profile")
    choose.add_argument(
        "--app",
        help="select the profile only for this app, which keeps it whenever it is in front",
    )
    focused = commands.add_parser(
        "focus",
        help="load the profile of the app in front, or the selection without APP",
    )
    focused.add_argument("app", nargs="?")
    focused.add_argument(
        "--default",
        metavar="PROFILE",
        help="the profile of an app that has no selection of its own",
    )
    commands.add_parser("guide", help="press the Guide button of every gamepad")
    keep = commands.add_parser(
        "hold",
        help="load a profile until this process or its parent ends, "
        "then load the selected profile again",
    )
    keep.add_argument("profile")
    latency = commands.add_parser(
        "low-latency",
        help="keep idle gamepads at their full poll rate (on), "
        "or let them poll less often to save power (off)",
    )
    latency.add_argument("mode", choices=["on", "off"])
    return parser.parse_args(argv)


def main(argv: list[str] | None = None) -> int:
    arguments = parse_arguments(argv)
    try:
        match arguments.command:
            case "json":
                print(json.dumps(asyncio.run(status())))
            case "set":
                asyncio.run(select(arguments.profile, arguments.app))
            case "focus":
                asyncio.run(focus(arguments.app, arguments.default))
            case "guide":
                asyncio.run(guide())
            case "apply":
                asyncio.run(apply())
            case "hold":
                asyncio.run(hold(arguments.profile))
            case "daemon":
                asyncio.run(daemon())
            case "low-latency":
                asyncio.run(set_low_latency(arguments.mode == "on"))
    except (ProfileError, DBusError, OSError) as e:
        log(e.text if isinstance(e, DBusError) else str(e))
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
