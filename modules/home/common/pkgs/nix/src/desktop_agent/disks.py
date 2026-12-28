"""Mounts the disks that the user plugs in."""

import asyncio
import contextlib
from collections.abc import Callable, Mapping
from dataclasses import dataclass

from bus import PROPERTIES, Bus, log
from dbus_fast import DBusError, Variant
from prompts import Field, Kind, Prompt, PromptCancelledError, Prompts, Source

UDISKS = "org.freedesktop.UDisks2"
UDISKS_PATH = "/org/freedesktop/UDisks2"
OBJECT_MANAGER = "org.freedesktop.DBus.ObjectManager"
BLOCK = "org.freedesktop.UDisks2.Block"
DRIVE = "org.freedesktop.UDisks2.Drive"
ENCRYPTED = "org.freedesktop.UDisks2.Encrypted"
FILESYSTEM = "org.freedesktop.UDisks2.Filesystem"
NO_OBJECT = "/"

PASSPHRASE_TIMEOUT = 300
# UDisks sends a burst of signals for each disk.
SETTLE = 0.15
# UDisks shows an unlocked disk before it lets the user mount it.
MOUNT_ATTEMPTS = 20
MOUNT_RETRY = 0.2

Interfaces = Mapping[str, Mapping[str, Variant]]


def text(value: Variant | None) -> str:
    """A string of UDisks, which gives paths as bytes that end with a zero."""
    if value is None:
        return ""
    if isinstance(value.value, bytes):
        return value.value.rstrip(b"\0").decode(errors="replace")
    return str(value.value)


@dataclass(frozen=True)
class Disk:
    path: str
    drive: str
    name: str
    size: int
    encrypted: bool
    # The unlocked side of an encrypted disk.
    cleartext: str
    mount_point: str
    filesystem: bool

    @property
    def locked(self) -> bool:
        return self.encrypted and not self.cleartext

    def encode(self) -> dict[str, object]:
        return {
            "id": self.path,
            "name": self.name,
            "size": self.size,
            "locked": self.locked,
            "mountPoint": self.mount_point,
        }


def mount_point(interfaces: Interfaces) -> str:
    points = interfaces.get(FILESYSTEM, {}).get("MountPoints")
    if points is None or not points.value:
        return ""
    return bytes(points.value[0]).rstrip(b"\0").decode(errors="replace")


def parse(objects: Mapping[str, Interfaces]) -> dict[str, Disk]:
    """The disks of the user. A disk of the system has a hint that says so."""
    cleartexts = {
        text(interfaces[BLOCK].get("CryptoBackingDevice")): path
        for path, interfaces in objects.items()
        if BLOCK in interfaces
    }
    disks = {}
    for path, interfaces in objects.items():
        block = interfaces.get(BLOCK)
        if block is None or not (FILESYSTEM in interfaces or ENCRYPTED in interfaces):
            continue
        if text(block.get("CryptoBackingDevice")) not in ("", NO_OBJECT):
            continue
        auto, ignore = block.get("HintAuto"), block.get("HintIgnore")
        if auto is None or not auto.value or (ignore is not None and ignore.value):
            continue
        drive = text(block.get("Drive"))
        details = objects.get(drive, {}).get(DRIVE, {})
        cleartext = cleartexts.get(path, "")
        inner = objects.get(cleartext, {}) if cleartext else interfaces
        model = f"{text(details.get('Vendor'))} {text(details.get('Model'))}".strip()
        label = text(inner.get(BLOCK, {}).get("IdLabel")) or text(block.get("IdLabel"))
        disks[path] = Disk(
            path=path,
            drive=drive,
            name=label or model or "Disk",
            size=int(block["Size"].value),
            encrypted=ENCRYPTED in interfaces,
            cleartext=cleartext,
            mount_point=mount_point(inner),
            filesystem=FILESYSTEM in inner,
        )
    return disks


class DiskError(Exception):
    pass


class Disks:
    def __init__(self, bus: Bus, prompts: Prompts, changed: Callable[[], None]) -> None:
        self._bus = bus
        self._prompts = prompts
        self._changed = changed
        self._disks: dict[str, Disk] = {}
        # A disk that the user ejects or locks must not mount again by itself.
        self._handled: set[str] = set()
        self._refresh: asyncio.TimerHandle | None = None
        self._work: set[asyncio.Task[None]] = set()

    def encode(self) -> list[dict[str, object]]:
        return [disk.encode() for disk in self._disks.values()]

    async def start(self) -> None:
        def signal(_path: str, _body: list[object]) -> None:
            self._schedule()

        for interface, member in (
            (OBJECT_MANAGER, "InterfacesAdded"),
            (OBJECT_MANAGER, "InterfacesRemoved"),
            (PROPERTIES, "PropertiesChanged"),
        ):
            await self._bus.listen(UDISKS, interface, member, signal)
        # UDisks starts when somebody calls it.
        with contextlib.suppress(DBusError):
            await self._update()

    def _schedule(self) -> None:
        if self._refresh is not None:
            self._refresh.cancel()
        self._refresh = asyncio.get_running_loop().call_later(
            SETTLE, lambda: self._spawn(self._update())
        )

    def _spawn(self, work: "asyncio._CoroutineLike[None]") -> None:
        async def run() -> None:
            try:
                await work
            except (DBusError, DiskError) as error:
                log(f"disks: {error}")

        task = asyncio.ensure_future(run())
        self._work.add(task)
        task.add_done_callback(self._work.discard)

    async def _update(self) -> None:
        (objects,) = await self._bus.call(
            UDISKS, UDISKS_PATH, OBJECT_MANAGER, "GetManagedObjects"
        )
        assert isinstance(objects, dict)
        disks = parse(objects)
        self._handled &= disks.keys()
        if disks != self._disks:
            self._disks = disks
            self._changed()
        for path in disks.keys() - self._handled:
            self._handled.add(path)
            self._spawn(self.open(path))

    async def _read(self, path: str) -> Disk:
        await self._update()
        disk = self._disks.get(path)
        if disk is None:
            raise DiskError("The disk is not there any more")
        return disk

    async def open(self, path: str) -> None:
        """Unlock the disk if it is encrypted, and mount it."""
        disk = await self._read(path)
        if disk.locked:
            await self._unlock(disk)
        for attempt in range(MOUNT_ATTEMPTS):
            if attempt:
                await asyncio.sleep(MOUNT_RETRY)
            disk = await self._read(path)
            if disk.mount_point:
                return
            if not disk.filesystem:
                continue
            try:
                await self._bus.call(
                    UDISKS, disk.cleartext or path, FILESYSTEM, "Mount", "a{sv}", {}
                )
            except DBusError as error:
                if not error.type.endswith("NotAuthorizedCanObtain"):
                    raise DiskError(f"{disk.name} could not be opened") from error
        if not (await self._read(path)).mount_point:
            raise DiskError(f"{disk.name} could not be opened")

    async def _unlock(self, disk: Disk) -> None:
        message = "This disk is encrypted"
        while True:
            try:
                answer = await self._prompts.ask(
                    Prompt(
                        Source.DISK,
                        Kind.INPUT,
                        disk.name,
                        message,
                        accept="Unlock",
                        fields=(Field("passphrase", "Password"),),
                    ),
                    PASSPHRASE_TIMEOUT,
                )
            except PromptCancelledError:
                raise DiskError(f"{disk.name} stays locked") from None
            try:
                await self._bus.call(
                    UDISKS,
                    disk.path,
                    ENCRYPTED,
                    "Unlock",
                    "sa{sv}",
                    answer["passphrase"],
                    {},
                )
                return
            except DBusError:
                message = "The last password was not correct"

    async def eject(self, path: str) -> None:
        """Close every part of the drive, and turn it off when it can do that."""
        drive = (await self._read(path)).drive
        for disk in [d for d in self._disks.values() if d.drive == drive]:
            if disk.mount_point:
                try:
                    await self._bus.call(
                        UDISKS,
                        disk.cleartext or disk.path,
                        FILESYSTEM,
                        "Unmount",
                        "a{sv}",
                        {},
                    )
                except DBusError as error:
                    raise DiskError(f"An app still uses {disk.name}") from error
            if disk.cleartext:
                await self._bus.call(UDISKS, disk.path, ENCRYPTED, "Lock", "a{sv}", {})
        # A card reader stays on, because only the card goes away.
        for member in ("PowerOff", "Eject"):
            with contextlib.suppress(DBusError):
                await self._bus.call(UDISKS, drive, DRIVE, member, "a{sv}", {})
                return
