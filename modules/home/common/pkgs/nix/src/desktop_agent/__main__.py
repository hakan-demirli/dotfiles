"""Answers the services that ask the user something, through the desktop shell.

NetworkManager asks for passwords and BlueZ asks to confirm a pairing. Both need
an agent on D-Bus, which Quickshell cannot be. This daemon is that agent. It
sends each question to the shell over a socket and waits for the answer.
"""

import argparse
import asyncio
import json
import os
import signal
import sys
from collections.abc import Awaitable, Mapping
from dataclasses import dataclass, field
from functools import partial
from pathlib import Path

import bluetooth
import secrets_agent
from bluetooth import BLUEZ, BLUEZ_AGENT_PATH, BluetoothAgent
from bus import PROGRAM, Bus, log
from dbus_fast import BusType, DBusError
from disks import DiskError, Disks
from networks import ConnectError, Networks
from prompts import Prompts
from secrets_agent import NM, NM_AGENT_PATH, NetworkAgent
from tray import App, UnclearError, open_menu, quit_app

LOGIND = "org.freedesktop.login1"
LOGIND_SELF = "/org/freedesktop/login1/user/self"
LOGIND_USER = "org.freedesktop.login1.User"
LOGIND_SESSION = "org.freedesktop.login1.Session"


@dataclass
class Clients:
    writers: set[asyncio.StreamWriter] = field(default_factory=set)

    def send(self, message: Mapping[str, object]) -> None:
        line = json.dumps(message, ensure_ascii=False).encode() + b"\n"
        for writer in tuple(self.writers):
            try:
                writer.write(line)
            except (OSError, ConnectionError):
                self.writers.discard(writer)


class Daemon:
    def __init__(self, socket_path: Path, system: Bus, session: Bus) -> None:
        self._socket_path = socket_path
        self._system = system
        self._session = session
        self._clients = Clients()
        self._prompts = Prompts(self._publish)
        self._networks = Networks(system)
        self._disks = Disks(system, self._prompts, self._publish)
        self._bluetooth = BluetoothAgent(
            self._prompts, partial(bluetooth.device_name, system), self._spawn
        )
        self._network = NetworkAgent(self._prompts)
        self._tasks: set[asyncio.Task[None]] = set()
        self._server: asyncio.Server | None = None

    async def start(self) -> None:
        self._system.raw.export(NM_AGENT_PATH, self._network)
        self._system.raw.export(BLUEZ_AGENT_PATH, self._bluetooth)
        await self._system.follow(
            NM, lambda: self._spawn(secrets_agent.register(self._system))
        )
        await self._system.follow(
            BLUEZ, lambda: self._spawn(bluetooth.register(self._system))
        )
        await bluetooth.follow_pairings(self._system, self._bluetooth)
        await self._follow_lock()

        self._socket_path.unlink(missing_ok=True)
        self._server = await asyncio.start_unix_server(
            self._serve, path=self._socket_path
        )
        self._socket_path.chmod(0o600)
        self._spawn(self._disks.start())

    async def stop(self) -> None:
        if self._server is not None:
            self._server.close()
        self._prompts.cancel_all()
        self._socket_path.unlink(missing_ok=True)
        for task in tuple(self._tasks):
            task.cancel()

    def _spawn(self, work: Awaitable[None]) -> None:
        async def run() -> None:
            try:
                await work
            except DBusError as error:
                log(f"{error.type}: {error.text}")
            except (UnclearError, ProcessLookupError) as error:
                log(str(error))

        task = asyncio.ensure_future(run())
        self._tasks.add(task)
        task.add_done_callback(self._tasks.discard)

    def _state(self) -> dict[str, object]:
        return {"prompts": self._prompts.encode(), "disks": self._disks.encode()}

    def _publish(self) -> None:
        self._clients.send(self._state())

    async def _follow_lock(self) -> None:
        def locked(_path: str, _body: list[object]) -> None:
            self._prompts.cancel_all()
            self._clients.send({"locked": True})

        try:
            display = await self._system.get(
                LOGIND, LOGIND_SELF, LOGIND_USER, "Display"
            )
        except DBusError as error:
            log(f"no session to follow: {error.text}")
            return
        assert isinstance(display, list | tuple)
        await self._system.listen(
            LOGIND, LOGIND_SESSION, "Lock", locked, path=str(display[1])
        )

    async def _serve(
        self, reader: asyncio.StreamReader, writer: asyncio.StreamWriter
    ) -> None:
        self._clients.writers.add(writer)
        try:
            writer.write(json.dumps(self._state()).encode() + b"\n")
            await writer.drain()
            async for request in reader:
                self._request(request)
        except (OSError, ConnectionError):
            pass
        finally:
            self._clients.writers.discard(writer)
            writer.close()

    def _request(self, line: bytes) -> None:
        try:
            request = json.loads(line)
        except ValueError:
            request = None
        match request:
            case {"answer": int(prompt_id), "values": dict(values)}:
                self._prompts.answer(
                    prompt_id, {str(k): str(v) for k, v in values.items()}
                )
            case {"cancel": int(prompt_id)}:
                self._prompts.cancel(prompt_id)
            case {"connect": dict(network)}:
                self._spawn(self._connect(network))
            case {"open_disk": str(path)}:
                self._spawn(self._disk(self._disks.open(path)))
            case {"eject_disk": str(path)}:
                self._spawn(self._disk(self._disks.eject(path)))
            case {"tray_menu": dict(app), "x": int(x), "y": int(y)}:
                self._spawn(open_menu(self._session, tray_app(app), x, y))
            case {"quit_app": dict(app)}:
                self._spawn(quit_app(self._session, tray_app(app)))
            case _:
                # The line can have a password, so the log does not show it.
                log("ignored a malformed request")

    async def _disk(self, work: Awaitable[None]) -> None:
        error = ""
        try:
            await work
        except DiskError as failure:
            error = str(failure)
        self._clients.send({"disk_error": error})

    async def _connect(self, network: Mapping[str, object]) -> None:
        error = ""
        try:
            await self._networks.connect(network)
        except ConnectError as failure:
            error = str(failure)
        except DBusError as failure:
            log(f"{failure.type}: {failure.text}")
            error = "NetworkManager could not make the connection"
        self._clients.send({"connected": network.get("ssid"), "error": error})


def tray_app(fields: Mapping[str, object]) -> App:
    return App(
        id=str(fields.get("id", "")),
        title=str(fields.get("title", "")),
        tooltip=str(fields.get("tooltip", "")),
    )


def default_socket_path() -> Path:
    runtime = os.environ.get("XDG_RUNTIME_DIR")
    if not runtime:
        raise SystemExit(f"{PROGRAM}: XDG_RUNTIME_DIR is unset; pass --socket")
    return Path(runtime) / f"{PROGRAM}.sock"


async def run(socket_path: Path) -> None:
    daemon = Daemon(
        socket_path,
        await Bus.connect(BusType.SYSTEM),
        await Bus.connect(BusType.SESSION),
    )
    stopped = asyncio.Event()
    loop = asyncio.get_running_loop()
    for number in (signal.SIGINT, signal.SIGTERM):
        loop.add_signal_handler(number, stopped.set)
    try:
        await daemon.start()
        await stopped.wait()
    finally:
        await daemon.stop()


def main() -> int:
    parser = argparse.ArgumentParser(prog=PROGRAM)
    parser.add_argument(
        "--socket",
        type=Path,
        help=f"control socket to serve (default: $XDG_RUNTIME_DIR/{PROGRAM}.sock)",
    )
    arguments = parser.parse_args()
    asyncio.run(run(arguments.socket or default_socket_path()))
    return 0


if __name__ == "__main__":
    sys.exit(main())
