"""Does for the apps in the tray what Quickshell cannot do."""

import asyncio
import os
import signal
from dataclasses import dataclass

from bus import DBUS, DBUS_PATH, PROPERTIES, Bus
from dbus_fast import DBusError, Variant

WATCHER = "org.kde.StatusNotifierWatcher"
WATCHER_PATH = "/StatusNotifierWatcher"
TRAY_ITEM = "org.kde.StatusNotifierItem"
TRAY_ITEM_PATH = "/StatusNotifierItem"


@dataclass(frozen=True)
class App:
    """What the shell knows about an app in the tray."""

    id: str
    title: str
    tooltip: str


class UnclearError(Exception):
    """No app, or more than one, looks like this."""


def text(value: Variant | None) -> str:
    return value.value if value is not None and isinstance(value.value, str) else ""


async def look(bus: Bus, address: str) -> tuple[tuple[str, str], App] | None:
    service, slash, path = address.partition("/")
    item = (service, f"/{path}" if slash else TRAY_ITEM_PATH)
    try:
        (values,) = await asyncio.wait_for(
            bus.call(*item, PROPERTIES, "GetAll", "s", TRAY_ITEM), timeout=1
        )
    except (DBusError, TimeoutError):
        return None
    assert isinstance(values, dict)
    # A tooltip is an icon with its name and pixels, a title, and a text.
    tooltip = values.get("ToolTip")
    return item, App(
        id=text(values.get("Id")),
        title=text(values.get("Title")),
        tooltip=str(tooltip.value[2]) if tooltip is not None else "",
    )


async def find(bus: Bus, app: App) -> tuple[str, str]:
    """The service and the object of an app, if only one looks like it."""
    addresses = await bus.get(
        WATCHER, WATCHER_PATH, WATCHER, "RegisteredStatusNotifierItems"
    )
    assert isinstance(addresses, list)
    seen = await asyncio.gather(*(look(bus, str(address)) for address in addresses))
    # An app that does not answer can be the one that is meant.
    matches = [entry for entry in seen if entry is None or entry[1] == app]
    if len(matches) != 1 or matches[0] is None:
        raise UnclearError(f"{len(matches)} apps can be {app.title or app.id}")
    return matches[0][0]


async def open_menu(bus: Bus, app: App, x: int, y: int) -> None:
    """Ask an app to draw its own menu.

    An app of Wine has no menu on D-Bus, and Quickshell shows only those.
    """
    service, path = await find(bus, app)
    await bus.call(service, path, TRAY_ITEM, "ContextMenu", "ii", x, y)


async def process_of(bus: Bus, service: str) -> int:
    (pid,) = await bus.call(
        DBUS, DBUS_PATH, DBUS, "GetConnectionUnixProcessID", "s", service
    )
    return int(str(pid))


async def quit_app(bus: Bus, app: App) -> None:
    """Ask the process of an app to end, which gives it time to save."""
    service, _ = await find(bus, app)
    pid = await process_of(bus, service)
    process = os.pidfd_open(pid)
    try:
        # The process can end before it is open, and its number can then belong
        # to another one. The service still has an owner only if it did not.
        if await process_of(bus, service) == pid:
            signal.pidfd_send_signal(process, signal.SIGTERM)
    finally:
        os.close(process)
