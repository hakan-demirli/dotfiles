"""Confirms the pairings of BlueZ."""

# mypy: disable-error-code="valid-type"

import contextlib
from collections.abc import Awaitable, Callable

from bus import PROPERTIES, Bus, log
from dbus_fast import DBusError
from dbus_fast.service import ServiceInterface, method
from prompts import Field, Kind, Prompt, PromptCancelledError, Prompts, Source

BLUEZ = "org.bluez"
BLUEZ_PATH = "/org/bluez"
BLUEZ_AGENT_MANAGER = "org.bluez.AgentManager1"
BLUEZ_AGENT = "org.bluez.Agent1"
BLUEZ_AGENT_PATH = "/org/desktopagent/bluetooth"
BLUEZ_DEVICE = "org.bluez.Device1"

STRING = "s"
PATH = "o"
UINT = "u"
UINT16 = "q"

# BlueZ stops waiting for its agent after one minute.
TIMEOUT = 55


class BluetoothError(DBusError):
    def __init__(self, name: str) -> None:
        super().__init__(f"org.bluez.Error.{name}", name)


class BluetoothAgent(ServiceInterface):
    def __init__(
        self,
        prompts: Prompts,
        device_name: Callable[[str], Awaitable[str]],
        spawn: Callable[[Awaitable[None]], None],
    ) -> None:
        super().__init__(BLUEZ_AGENT)
        self._prompts = prompts
        self._device_name = device_name
        self._spawn = spawn
        self._current: int | None = None

    def dismiss(self) -> None:
        if self._current is not None:
            self._prompts.cancel(self._current)

    def _remember(self, prompt_id: int) -> None:
        self._current = prompt_id

    async def _ask(self, prompt: Prompt) -> dict[str, str]:
        self.dismiss()
        try:
            return await self._prompts.ask(prompt, TIMEOUT, self._remember)
        except PromptCancelledError:
            raise BluetoothError("Rejected") from None

    async def _confirm(self, device: str, message: str, code: str = "") -> None:
        await self._ask(
            Prompt(
                Source.BLUETOOTH,
                Kind.CONFIRM,
                await self._device_name(device),
                message,
                accept="Pair",
                code=code,
            )
        )

    async def _input(self, device: str, label: str) -> str:
        answer = await self._ask(
            Prompt(
                Source.BLUETOOTH,
                Kind.INPUT,
                await self._device_name(device),
                "Type the code of the device",
                accept="Pair",
                fields=(Field("code", label, secret=False),),
            )
        )
        return answer.get("code", "")

    async def _display(self, device: str, code: str) -> None:
        with contextlib.suppress(BluetoothError):
            await self._ask(
                Prompt(
                    Source.BLUETOOTH,
                    Kind.DISPLAY,
                    await self._device_name(device),
                    "Type this code on the device, then press Enter on it",
                    accept="Hide",
                    code=code,
                )
            )

    @method(name="Release")
    def release(self) -> None:
        self.dismiss()

    @method(name="Cancel")
    def cancel(self) -> None:
        self.dismiss()

    @method(name="RequestPinCode")
    async def request_pin_code(self, device: PATH) -> STRING:
        code = await self._input(device, "PIN")
        if not 1 <= len(code) <= 16:
            raise BluetoothError("Rejected")
        return code

    @method(name="RequestPasskey")
    async def request_passkey(self, device: PATH) -> UINT:
        code = await self._input(device, "Code")
        if not code.isascii() or not code.isdigit() or int(code) > 999999:
            raise BluetoothError("Rejected")
        return int(code)

    @method(name="DisplayPinCode")
    def display_pin_code(self, device: PATH, code: STRING) -> None:
        self._spawn(self._display(device, code))

    @method(name="DisplayPasskey")
    def display_passkey(self, device: PATH, code: UINT, entered: UINT16) -> None:
        # BlueZ calls this again for each digit that the user types.
        if entered == 0:
            self._spawn(self._display(device, f"{code:06d}"))

    @method(name="RequestConfirmation")
    async def request_confirmation(self, device: PATH, code: UINT) -> None:
        await self._confirm(
            device, "Pair if the device shows the same code", f"{code:06d}"
        )

    @method(name="RequestAuthorization")
    async def request_authorization(self, device: PATH) -> None:
        await self._confirm(device, "This device wants to pair with this computer")

    @method(name="AuthorizeService")
    async def authorize_service(self, device: PATH, service: STRING) -> None:
        await self._confirm(device, "This device wants to connect to this computer")


async def device_name(bus: Bus, path: str) -> str:
    try:
        return str(await bus.get(BLUEZ, path, BLUEZ_DEVICE, "Alias"))
    except DBusError:
        return "Bluetooth device"


async def register(bus: Bus) -> None:
    await bus.call(
        BLUEZ,
        BLUEZ_PATH,
        BLUEZ_AGENT_MANAGER,
        "RegisterAgent",
        "os",
        BLUEZ_AGENT_PATH,
        "KeyboardDisplay",
    )
    await bus.call(
        BLUEZ,
        BLUEZ_PATH,
        BLUEZ_AGENT_MANAGER,
        "RequestDefaultAgent",
        "o",
        BLUEZ_AGENT_PATH,
    )
    log("registered with BlueZ")


async def follow_pairings(bus: Bus, agent: BluetoothAgent) -> None:
    def changed(_path: str, body: list[object]) -> None:
        interface, values, _ = body
        # The code of a pairing is of no use when the pairing is complete.
        if (
            interface == BLUEZ_DEVICE
            and isinstance(values, dict)
            and "Paired" in values
        ):
            agent.dismiss()

    await bus.listen(BLUEZ, PROPERTIES, "PropertiesChanged", changed)
