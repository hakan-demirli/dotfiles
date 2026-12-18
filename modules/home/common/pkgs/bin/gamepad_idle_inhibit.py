#!/usr/bin/env python3

import argparse
import asyncio
import contextlib
import os
import signal
import sys
from dataclasses import dataclass

import evdev
import pyudev
from dbus_fast import BusType, DBusError
from dbus_fast.aio import MessageBus, ProxyInterface
from evdev import ecodes

PROGRAM = "gamepad-idle-inhibit"
LOGIN1_SERVICE = "org.freedesktop.login1"
LOGIN1_PATH = "/org/freedesktop/login1"
LOGIN1_MANAGER = "org.freedesktop.login1.Manager"
GAMEPAD_BUTTONS = frozenset({ecodes.BTN_GAMEPAD, ecodes.BTN_JOYSTICK})
DEFLECTION = 0.2


def log(message: str) -> None:
    print(f"{PROGRAM}: {message}", file=sys.stderr, flush=True)


@dataclass(frozen=True)
class Axis:
    rest: int
    span: int

    def moved(self, value: int) -> bool:
        return abs(value - self.rest) >= self.span * DEFLECTION


def gamepad_axes(device: evdev.InputDevice) -> dict[int, Axis] | None:
    capabilities = device.capabilities(absinfo=True)
    if GAMEPAD_BUTTONS.isdisjoint(capabilities.get(ecodes.EV_KEY, [])):
        return None

    axes = {}
    for code, info in capabilities.get(ecodes.EV_ABS, []):
        span = info.max - info.min
        if span > 0:
            rest = (info.min + info.max) // 2 if info.min < 0 else info.min
            axes[code] = Axis(rest=rest, span=span)
    return axes


class Inhibitor:
    def __init__(self, manager: ProxyInterface, hold: float) -> None:
        self._manager = manager
        self._hold = hold
        self._descriptor: int | None = None
        self._release: asyncio.TimerHandle | None = None
        self._acquiring = False

    async def activity(self) -> None:
        loop = asyncio.get_running_loop()
        if self._release is not None:
            self._release.cancel()
        self._release = loop.call_later(self._hold, self.release)
        if self._descriptor is not None or self._acquiring:
            return

        self._acquiring = True
        try:
            descriptor = await self._manager.call_inhibit(
                "idle", PROGRAM, "A gamepad is in use", "block"
            )
        except DBusError as e:
            log(f"cannot inhibit idle: {e.text}")
            return
        finally:
            self._acquiring = False

        if self._release is None or self._release.cancelled():
            os.close(descriptor)
            return
        self._descriptor = descriptor
        log("inhibiting idle")

    def release(self) -> None:
        if self._release is not None:
            self._release.cancel()
            self._release = None
        if self._descriptor is not None:
            os.close(self._descriptor)
            self._descriptor = None
            log("idle allowed")


class Watcher:
    def __init__(self, inhibitor: Inhibitor) -> None:
        self._inhibitor = inhibitor
        self._watched: dict[str, asyncio.Task[None]] = {}

    def add(self, path: str) -> None:
        if path in self._watched or not os.path.basename(path).startswith("event"):
            return
        try:
            device = evdev.InputDevice(path)
        except OSError:
            return
        axes = gamepad_axes(device)
        if axes is None:
            device.close()
            return
        log(f"watching {device.name} at {path}")
        task = asyncio.create_task(self._read(device, axes))
        self._watched[path] = task
        task.add_done_callback(lambda _: self._watched.pop(path, None))

    async def _read(self, device: evdev.InputDevice, axes: dict[int, Axis]) -> None:
        try:
            async for event in device.async_read_loop():
                if (event.type == ecodes.EV_KEY and event.value == 1) or (
                    event.type == ecodes.EV_ABS
                    and event.code in axes
                    and axes[event.code].moved(event.value)
                ):
                    await self._inhibitor.activity()
        except OSError:
            pass
        finally:
            with contextlib.suppress(OSError):
                device.close()

    def stop(self) -> None:
        for task in tuple(self._watched.values()):
            task.cancel()


async def run(hold: float) -> None:
    bus = await MessageBus(bus_type=BusType.SYSTEM, negotiate_unix_fd=True).connect()
    introspection = await bus.introspect(LOGIN1_SERVICE, LOGIN1_PATH)
    manager = bus.get_proxy_object(
        LOGIN1_SERVICE, LOGIN1_PATH, introspection
    ).get_interface(LOGIN1_MANAGER)
    inhibitor = Inhibitor(manager, hold)
    watcher = Watcher(inhibitor)

    context = pyudev.Context()
    monitor = pyudev.Monitor.from_netlink(context)
    monitor.filter_by("input")
    monitor.start()

    def on_udev() -> None:
        while (device := monitor.poll(timeout=0)) is not None:
            if device.action == "add" and device.device_node:
                watcher.add(device.device_node)

    loop = asyncio.get_running_loop()
    loop.add_reader(monitor.fileno(), on_udev)
    for device in context.list_devices(subsystem="input"):
        if device.device_node:
            watcher.add(device.device_node)

    stopped = loop.create_future()

    def on_signal() -> None:
        if not stopped.done():
            stopped.set_result(None)

    for number in (signal.SIGINT, signal.SIGTERM):
        loop.add_signal_handler(number, on_signal)
    try:
        await stopped
    finally:
        loop.remove_reader(monitor.fileno())
        watcher.stop()
        inhibitor.release()
        bus.disconnect()


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(
        prog=PROGRAM,
        description="Keep the session from idling while a gamepad is in use.",
    )
    parser.add_argument(
        "--hold",
        type=float,
        default=60.0,
        help="seconds to keep the session awake after the last gamepad input",
    )
    arguments = parser.parse_args(argv)
    try:
        asyncio.run(run(arguments.hold))
    except DBusError as e:
        log(e.text)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
