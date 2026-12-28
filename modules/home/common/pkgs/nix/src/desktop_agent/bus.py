"""A connection to D-Bus."""

import sys
from collections.abc import Callable
from typing import Self

from dbus_fast import BusType, DBusError, Message, MessageType, Variant
from dbus_fast.aio import MessageBus

PROGRAM = "desktop-agent"

DBUS = "org.freedesktop.DBus"
DBUS_PATH = "/org/freedesktop/DBus"
PROPERTIES = "org.freedesktop.DBus.Properties"


def log(message: str) -> None:
    print(f"{PROGRAM}: {message}", file=sys.stderr, flush=True)


class Bus:
    """A connection to D-Bus with typed calls and signals by match rule."""

    def __init__(self, bus: MessageBus) -> None:
        self.raw = bus
        self._handlers: list[
            tuple[str, str, Callable[[str, list[object]], None], str | None]
        ] = []
        bus.add_message_handler(self._dispatch)

    @classmethod
    async def connect(cls, kind: BusType) -> Self:
        return cls(await MessageBus(bus_type=kind).connect())

    async def call(
        self,
        service: str,
        path: str,
        interface: str,
        member: str,
        signature: str = "",
        *body: object,
    ) -> list[object]:
        reply = await self.raw.call(
            Message(
                destination=service,
                path=path,
                interface=interface,
                member=member,
                signature=signature,
                body=list(body),
            )
        )
        if reply is None:
            raise DBusError("org.freedesktop.DBus.Error.NoReply", f"{member}: no reply")
        if reply.message_type is MessageType.ERROR:
            text = str(reply.body[0]) if reply.body else member
            raise DBusError(reply.error_name or "org.freedesktop.DBus.Error", text)
        return list(reply.body)

    async def get(self, service: str, path: str, interface: str, name: str) -> object:
        (value,) = await self.call(
            service, path, PROPERTIES, "Get", "ss", interface, name
        )
        assert isinstance(value, Variant)
        return value.value

    async def listen(
        self,
        service: str,
        interface: str,
        member: str,
        handler: Callable[[str, list[object]], None],
        path: str | None = None,
    ) -> None:
        rule = f"type='signal',sender='{service}',interface='{interface}',member='{member}'"
        if path is not None:
            rule += f",path='{path}'"
        self._handlers.append((interface, member, handler, path))
        await self.call(DBUS, DBUS_PATH, DBUS, "AddMatch", "s", rule)

    async def follow(self, service: str, appeared: Callable[[], None]) -> None:
        """Call back each time the service starts, and once if it runs already."""

        def changed(_path: str, body: list[object]) -> None:
            name, _old, new = body
            if name == service and new:
                appeared()

        await self.listen(DBUS, DBUS, "NameOwnerChanged", changed)
        (running,) = await self.call(
            DBUS, DBUS_PATH, DBUS, "NameHasOwner", "s", service
        )
        if running:
            appeared()

    def _dispatch(self, message: Message) -> None:
        if message.message_type is not MessageType.SIGNAL:
            return
        for interface, member, handler, path in tuple(self._handlers):
            if (message.interface, message.member) == (interface, member) and (
                path is None or path == message.path
            ):
                handler(message.path or "", list(message.body))
