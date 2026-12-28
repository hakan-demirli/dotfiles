"""Gives NetworkManager the passwords that its profiles lack."""

# mypy: disable-error-code="valid-type"

import asyncio
import configparser
import contextlib
import enum
from collections.abc import Mapping
from dataclasses import dataclass
from pathlib import Path

from bus import PROGRAM, Bus, log
from dbus_fast import DBusError, Variant
from dbus_fast.service import ServiceInterface, method
from prompts import Field, Kind, Prompt, PromptCancelledError, Prompts, Source

NM = "org.freedesktop.NetworkManager"
NM_AGENT_MANAGER = "org.freedesktop.NetworkManager.AgentManager"
NM_AGENT_MANAGER_PATH = "/org/freedesktop/NetworkManager/AgentManager"
NM_AGENT = "org.freedesktop.NetworkManager.SecretAgent"
NM_AGENT_PATH = "/org/freedesktop/NetworkManager/SecretAgent"
NM_CAPABILITY_VPN_HINTS = 0x1

STRING = "s"
PATH = "o"
UINT = "u"
STRINGS = "as"
SETTINGS = "a{sa{sv}}"

# NetworkManager stops waiting for its agent after two minutes.
TIMEOUT = 115

VPN_PLUGIN_DIRECTORIES = (
    Path("/etc/NetworkManager/VPN"),
    Path("/usr/lib/NetworkManager/VPN"),
)
VPN_MESSAGE_HINT = "x-vpn-message:"

Settings = dict[str, dict[str, object]]


def plain(settings: Mapping[str, Mapping[str, Variant]]) -> Settings:
    return {
        name: {key: value.value for key, value in values.items()}
        for name, values in settings.items()
    }


class SecretFlags(enum.IntFlag):
    NONE = 0
    AGENT_OWNED = 1
    NOT_SAVED = 2
    NOT_REQUIRED = 4


class RequestFlags(enum.IntFlag):
    NONE = 0
    ALLOW_INTERACTION = 0x1
    REQUEST_NEW = 0x2
    USER_REQUESTED = 0x4


def secret_flags(settings: Settings, setting: str, key: str) -> SecretFlags:
    values = settings.get(setting, {})
    if setting == "vpn":
        data = values.get("data")
        raw = data.get(f"{key}-flags", 0) if isinstance(data, dict) else 0
    elif key.startswith("wep-key"):
        raw = values.get("wep-key-flags", 0)
    else:
        raw = values.get(f"{key}-flags", 0)
    try:
        return SecretFlags(int(str(raw)))
    except ValueError:
        return SecretFlags.NONE


def wireless_fields(security: Mapping[str, object]) -> tuple[Field, ...]:
    match security.get("key-mgmt"):
        case "wpa-psk" | "sae":
            return (Field("psk", "Password"),)
        case "none":
            index = security.get("wep-tx-keyidx", 0)
            return (Field(f"wep-key{index}", "Key"),)
        case "ieee8021x" if security.get("auth-alg") == "leap":
            return (Field("leap-password", "Password"),)
        case _:
            return ()


def enterprise_fields(settings: Mapping[str, object]) -> tuple[Field, ...]:
    methods = settings.get("eap")
    first = methods[0] if isinstance(methods, list) and methods else ""
    if first == "tls":
        return (Field("private-key-password", "Password of the private key"),)
    return (Field("password", "Password"),)


SIMPLE_FIELDS: Mapping[str, tuple[Field, ...]] = {
    "gsm": (Field("password", "Password"),),
    "cdma": (Field("password", "Password"),),
    "pppoe": (Field("password", "Password"),),
    "adsl": (Field("password", "Password"),),
    "wireguard": (Field("private-key", "Private key"),),
    "macsec": (Field("mka-cak", "Key"),),
}


def fields_of(settings: Settings, setting: str, hints: list[str]) -> tuple[Field, ...]:
    values = settings.get(setting, {})
    match setting:
        case "802-11-wireless-security":
            return wireless_fields(values)
        case "802-1x":
            return enterprise_fields(values)
        case "gsm" if "pin" in hints:
            return (Field("pin", "PIN of the SIM card"),)
        case _:
            return SIMPLE_FIELDS.get(setting, ())


@dataclass(frozen=True)
class VpnPlugin:
    service: str
    dialog: str
    external_ui: bool
    hints: bool


def vpn_plugin(service: str) -> VpnPlugin | None:
    for directory in VPN_PLUGIN_DIRECTORIES:
        for path in sorted(directory.glob("*.name")):
            parser = configparser.ConfigParser(interpolation=None, strict=False)
            with contextlib.suppress(OSError, configparser.Error):
                parser.read(path)
            names = {parser.get("VPN Connection", "service", fallback="")}
            names |= set(
                parser.get("VPN Connection", "aliases", fallback="").split(";")
            )
            dialog = parser.get("GNOME", "auth-dialog", fallback="")
            if service in names and dialog:
                return VpnPlugin(
                    service=service,
                    dialog=str((path.parent / dialog).resolve()),
                    external_ui=parser.getboolean(
                        "GNOME", "supports-external-ui-mode", fallback=False
                    ),
                    hints=parser.getboolean("GNOME", "supports-hints", fallback=False),
                )
    return None


@dataclass(frozen=True)
class VpnQuestion:
    title: str
    message: str
    known: dict[str, str]
    fields: tuple[Field, ...]


def parse_vpn_dialog(output: str) -> VpnQuestion:
    parser = configparser.ConfigParser(interpolation=None, strict=False)
    parser.optionxform = str  # type: ignore[assignment,method-assign]
    parser.read_string(output)
    known = {}
    fields = []
    for name in parser.sections():
        if name == "VPN Plugin UI":
            continue
        entry = parser[name]
        value = entry.get("Value", "")
        if entry.getboolean("ShouldAsk", fallback=False):
            label = (entry.get("Label") or name).replace("_", "").rstrip(":")
            secret = entry.getboolean("IsSecret", fallback=False)
            fields.append(Field(name, label, secret=secret, value=value))
        else:
            known[name] = value
    return VpnQuestion(
        title=parser.get("VPN Plugin UI", "Title", fallback=""),
        message=parser.get("VPN Plugin UI", "Description", fallback=""),
        known=known,
        fields=tuple(fields),
    )


class Keyring:
    """Keeps the secrets that NetworkManager leaves to its agent.

    The attributes are those of nm-applet, so its secrets stay readable.
    """

    @staticmethod
    def _attributes(connection: str, setting: str, key: str) -> list[str]:
        return [
            "connection-uuid",
            connection,
            "setting-name",
            setting,
            "setting-key",
            key,
        ]

    async def _run(self, *args: str, text: str | None = None) -> tuple[int, str]:
        process = await asyncio.create_subprocess_exec(
            "secret-tool",
            *args,
            stdin=asyncio.subprocess.PIPE,
            stdout=asyncio.subprocess.PIPE,
            stderr=asyncio.subprocess.DEVNULL,
        )
        output, _ = await process.communicate(None if text is None else text.encode())
        return process.returncode or 0, output.decode(errors="replace")

    async def lookup(self, connection: str, setting: str, key: str) -> str | None:
        code, output = await self._run(
            "lookup", *self._attributes(connection, setting, key)
        )
        return output if code == 0 and output else None

    async def store(
        self, name: str, connection: str, setting: str, key: str, value: str
    ) -> None:
        code, _ = await self._run(
            "store",
            f"--label=Network secret for {name}/{setting}/{key}",
            *self._attributes(connection, setting, key),
            text=value,
        )
        if code != 0:
            log(f"the keyring did not store {setting}.{key} of {connection}")

    async def clear(self, connection: str) -> None:
        await self._run("clear", "connection-uuid", connection)


class SecretError(DBusError):
    def __init__(self, name: str, text: str) -> None:
        super().__init__(f"{NM_AGENT}.{name}", text)


class NetworkAgent(ServiceInterface):
    def __init__(self, prompts: Prompts) -> None:
        super().__init__(NM_AGENT)
        self._prompts = prompts
        self._keyring = Keyring()
        self._asked: dict[tuple[str, str], int] = {}

    @method(name="GetSecrets")
    async def get_secrets(
        self,
        connection: SETTINGS,
        path: PATH,
        setting: STRING,
        hints: STRINGS,
        flags: UINT,
    ) -> SETTINGS:
        settings = plain(connection)
        request = RequestFlags(flags & 0x7)
        if setting == "vpn":
            secrets = await self._vpn(settings, path, hints, request)
            return {"vpn": {"secrets": Variant("a{ss}", secrets)}}
        secrets = await self._simple(settings, path, setting, hints, request)
        return {setting: {key: Variant("s", value) for key, value in secrets.items()}}

    @method(name="CancelGetSecrets")
    def cancel_get_secrets(self, path: PATH, setting: STRING) -> None:
        prompt_id = self._asked.get((path, setting))
        if prompt_id is not None:
            self._prompts.cancel(prompt_id)

    @method(name="SaveSecrets")
    async def save_secrets(self, connection: SETTINGS, path: PATH) -> None:
        settings = plain(connection)
        for setting, values in settings.items():
            entries = values.get("secrets") if setting == "vpn" else values
            if not isinstance(entries, dict):
                continue
            secrets = {
                key: value for key, value in entries.items() if isinstance(value, str)
            }
            await self._save(settings, setting, secrets)

    @method(name="DeleteSecrets")
    async def delete_secrets(self, connection: SETTINGS, path: PATH) -> None:
        await self._keyring.clear(self._uuid(plain(connection)))

    @staticmethod
    def _uuid(settings: Settings) -> str:
        return str(settings.get("connection", {}).get("uuid", ""))

    @staticmethod
    def _name(settings: Settings) -> str:
        return str(settings.get("connection", {}).get("id", "network"))

    async def _save(
        self, settings: Settings, setting: str, secrets: Mapping[str, str]
    ) -> None:
        for key, value in secrets.items():
            flags = secret_flags(settings, setting, key)
            if SecretFlags.AGENT_OWNED in flags and SecretFlags.NOT_SAVED not in flags:
                await self._keyring.store(
                    self._name(settings), self._uuid(settings), setting, key, value
                )

    async def _stored(
        self, settings: Settings, setting: str, fields: tuple[Field, ...]
    ) -> dict[str, str]:
        found = {}
        for entry in fields:
            if SecretFlags.AGENT_OWNED not in secret_flags(
                settings, setting, entry.name
            ):
                continue
            value = await self._keyring.lookup(
                self._uuid(settings), setting, entry.name
            )
            if value is not None:
                found[entry.name] = value
        return found

    async def _ask(self, path: str, setting: str, prompt: Prompt) -> dict[str, str]:
        key = (path, setting)
        previous = self._asked.get(key)
        if previous is not None:
            self._prompts.cancel(previous)

        def remember(prompt_id: int) -> None:
            self._asked[key] = prompt_id

        try:
            return await self._prompts.ask(prompt, TIMEOUT, remember)
        except PromptCancelledError:
            raise SecretError("UserCanceled", "The user did not answer") from None
        finally:
            self._asked.pop(key, None)

    async def _simple(
        self,
        settings: Settings,
        path: str,
        setting: str,
        hints: list[str],
        request: RequestFlags,
    ) -> dict[str, str]:
        fields = fields_of(settings, setting, hints)
        if not fields:
            raise SecretError("NoSecrets", f"No question is known for {setting}")
        again = RequestFlags.REQUEST_NEW in request
        if not again:
            stored = await self._stored(settings, setting, fields)
            if len(stored) == len(fields):
                return stored
        if RequestFlags.ALLOW_INTERACTION not in request:
            raise SecretError("NoSecrets", "The user may not be asked now")

        name = self._name(settings)
        identity = str(settings.get(setting, {}).get("identity", ""))
        message = (
            f"Sign in as {identity}" if identity else "This network needs a password"
        )
        if again and setting == "802-1x":
            # NetworkManager does not say which of the two it was.
            message = (
                f"The password is wrong, or this is not the real network. {message}"
            )
        elif again:
            message = f"The last password was not accepted. {message}"
        secrets = await self._ask(
            path,
            setting,
            Prompt(
                Source.NETWORK,
                Kind.INPUT,
                name,
                message,
                accept="Connect",
                fields=fields,
            ),
        )
        await self._save(settings, setting, secrets)
        return secrets

    async def _vpn(
        self,
        settings: Settings,
        path: str,
        hints: list[str],
        request: RequestFlags,
    ) -> dict[str, str]:
        service = str(settings.get("vpn", {}).get("service-type", ""))
        plugin = vpn_plugin(service)
        messages = [
            hint.removeprefix(VPN_MESSAGE_HINT)
            for hint in hints
            if hint.startswith(VPN_MESSAGE_HINT)
        ]
        if plugin is not None and plugin.external_ui:
            question = await self._vpn_dialog(settings, plugin, hints, request)
        else:
            wanted = [h for h in hints if not h.startswith(VPN_MESSAGE_HINT)]
            question = VpnQuestion(
                title="",
                message="",
                known={},
                fields=tuple(
                    Field(name, name.replace("-", " ").capitalize())
                    for name in wanted or ["password"]
                ),
            )
        if not question.fields:
            return question.known
        if RequestFlags.REQUEST_NEW not in request:
            stored = await self._stored(settings, "vpn", question.fields)
            if len(stored) == len(question.fields):
                return question.known | stored
        if RequestFlags.ALLOW_INTERACTION not in request:
            raise SecretError("NoSecrets", "The user may not be asked now")
        answers = await self._ask(
            path,
            "vpn",
            Prompt(
                Source.NETWORK,
                Kind.INPUT,
                question.title or self._name(settings),
                " ".join(messages) or question.message or "This VPN needs a password",
                accept="Connect",
                fields=question.fields,
            ),
        )
        await self._save(settings, "vpn", answers)
        return question.known | answers

    async def _vpn_dialog(
        self,
        settings: Settings,
        plugin: VpnPlugin,
        hints: list[str],
        request: RequestFlags,
    ) -> VpnQuestion:
        args = [
            *("-u", self._uuid(settings)),
            *("-n", self._name(settings)),
            *("-s", plugin.service),
            "--external-ui-mode",
        ]
        if RequestFlags.ALLOW_INTERACTION in request:
            args.append("-i")
        if RequestFlags.REQUEST_NEW in request:
            args.append("-r")
        if plugin.hints:
            args += [part for hint in hints for part in ("-t", hint)]

        vpn = settings.get("vpn", {})
        lines = []
        for kind, name in (("DATA", "data"), ("SECRET", "secrets")):
            values = vpn.get(name)
            if isinstance(values, dict):
                for key, value in values.items():
                    lines.append(f"{kind}_KEY={key}\n{kind}_VAL={value}\n\n")
        lines.append("DONE\n\nQUIT\n\n")

        process = await asyncio.create_subprocess_exec(
            plugin.dialog,
            *args,
            stdin=asyncio.subprocess.PIPE,
            stdout=asyncio.subprocess.PIPE,
        )
        output, _ = await process.communicate("".join(lines).encode())
        if process.returncode:
            raise SecretError("InternalError", f"{plugin.dialog} failed")
        try:
            return parse_vpn_dialog(output.decode())
        except (configparser.Error, ValueError) as error:
            raise SecretError(
                "InternalError", f"{plugin.dialog} gave no question"
            ) from error


async def register(bus: Bus) -> None:
    await bus.call(
        NM,
        NM_AGENT_MANAGER_PATH,
        NM_AGENT_MANAGER,
        "RegisterWithCapabilities",
        "su",
        PROGRAM,
        NM_CAPABILITY_VPN_HINTS,
    )
    log("registered with NetworkManager")
