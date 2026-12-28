"""Makes the profiles of new networks."""

import asyncio
import contextlib
import getpass
import os
import ssl
import uuid
from collections.abc import Mapping
from pathlib import Path

from bus import Bus
from dbus_fast import DBusError, Variant

NM = "org.freedesktop.NetworkManager"
NM_PATH = "/org/freedesktop/NetworkManager"
NM_ACTIVE = "org.freedesktop.NetworkManager.Connection.Active"
NM_CONNECTION = "org.freedesktop.NetworkManager.Settings.Connection"
NM_ACTIVE_ACTIVATED = 2
NM_ACTIVE_DEACTIVATED = 4


class ConnectError(ValueError):
    pass


def required(request: Mapping[str, object], name: str, label: str) -> str:
    value = request.get(name)
    if not isinstance(value, str) or not value:
        raise ConnectError(f"{label} is missing")
    return value


class Files:
    """The certificates of a profile, as files of the user.

    wpa_supplicant cannot read the files that NetworkManager keeps for a
    profile of the system. For a profile of a user, NetworkManager reads the
    files itself and passes on what is in them.
    """

    def __init__(self, directory: Path, profile: str) -> None:
        self._directory = directory
        self._profile = profile
        self.paths: list[Path] = []

    def _add(self, name: str, data: bytes) -> Variant:
        self._directory.mkdir(mode=0o700, parents=True, exist_ok=True)
        path = self._directory / f"{self._profile}-{name}"
        path.touch(mode=0o600)
        path.write_bytes(data)
        self.paths.append(path)
        return Variant("ay", f"file://{path}".encode() + b"\0")

    @staticmethod
    def _read(value: str) -> bytes:
        path = Path(value).expanduser()
        try:
            return path.read_bytes()
        except OSError as error:
            raise ConnectError(f"{path} could not be read") from error

    def certificate(self, name: str, value: str) -> Variant:
        data = self._read(value)
        if b"-----BEGIN CERTIFICATE-----" in data:
            try:
                data = ssl.PEM_cert_to_DER_cert(data.decode())
            except ValueError as error:
                raise ConnectError(f"{value} must have one certificate") from error
        return self._add(name, data)

    def private_key(self, name: str, value: str) -> Variant:
        return self._add(name, self._read(value))

    def remove(self) -> None:
        for path in self.paths:
            path.unlink(missing_ok=True)


def server_check(request: Mapping[str, object], files: Files) -> dict[str, Variant]:
    """What proves that the server is the real one, before it gets a password."""
    domain = required(request, "server_domain", "The name of the server")
    if "." not in domain.strip("."):
        raise ConnectError("The name of the server must be a full name")
    checks = {"domain-suffix-match": Variant("s", domain)}
    authority = request.get("ca_cert")
    if isinstance(authority, str) and authority:
        checks["ca-cert"] = files.certificate("ca.der", authority)
    else:
        checks["system-ca-certs"] = Variant("b", True)
    return checks


def enterprise_settings(
    request: Mapping[str, object], files: Files
) -> dict[str, Variant]:
    identity = required(request, "identity", "The user name")
    settings = {"identity": Variant("s", identity)}
    anonymous = request.get("anonymous_identity")
    if isinstance(anonymous, str) and anonymous:
        settings["anonymous-identity"] = Variant("s", anonymous)
    match request.get("eap"):
        case "peap" | "ttls" as eap:
            inner = str(request.get("inner_auth") or "mschapv2")
            settings |= server_check(request, files)
            settings["eap"] = Variant("as", [eap])
            settings["phase2-auth"] = Variant("s", inner)
            settings["password"] = Variant(
                "s", required(request, "password", "The password")
            )
        case "pwd":
            # The password proves both sides, so there is no certificate.
            settings["eap"] = Variant("as", ["pwd"])
            settings["password"] = Variant(
                "s", required(request, "password", "The password")
            )
        case "tls":
            settings |= server_check(request, files)
            settings["eap"] = Variant("as", ["tls"])
            settings["client-cert"] = files.certificate(
                "user.der",
                required(request, "client_cert", "The certificate of the user"),
            )
            settings["private-key"] = files.private_key(
                "key", required(request, "private_key", "The private key")
            )
            settings["private-key-password"] = Variant(
                "s", str(request.get("private_key_password") or "")
            )
        case other:
            raise ConnectError(f"The login method {other!r} is unknown")
    return settings


def security_settings(
    request: Mapping[str, object], files: Files
) -> dict[str, dict[str, Variant]]:
    name = "802-11-wireless-security"
    match request.get("security"):
        case "open":
            return {}
        case "owe":
            return {name: {"key-mgmt": Variant("s", "owe")}}
        case "wep":
            return {
                name: {
                    "key-mgmt": Variant("s", "none"),
                    "wep-key0": Variant("s", required(request, "password", "The key")),
                }
            }
        case "wpa-psk" | "sae" as key_mgmt:
            password = required(request, "password", "The password")
            return {
                name: {
                    "key-mgmt": Variant("s", key_mgmt),
                    "psk": Variant("s", password),
                }
            }
        case "wpa-eap" | "wpa-eap-suite-b-192" as key_mgmt:
            return {
                name: {"key-mgmt": Variant("s", key_mgmt)},
                "802-1x": enterprise_settings(request, files),
            }
        case other:
            raise ConnectError(f"The security {other!r} is unknown")


def wireless_profile(
    request: Mapping[str, object], profile: str, files: Files
) -> dict[str, dict[str, Variant]]:
    ssid = required(request, "ssid", "The name of the network")
    security = security_settings(request, files)
    connection = {
        "id": Variant("s", ssid),
        "uuid": Variant("s", profile),
        "type": Variant("s", "802-11-wireless"),
    }
    if files.paths:
        connection["permissions"] = Variant("as", [f"user:{getpass.getuser()}:"])
    return {
        "connection": connection,
        "802-11-wireless": {
            "ssid": Variant("ay", ssid.encode()),
            "mode": Variant("s", "infrastructure"),
            "hidden": Variant("b", request.get("hidden") is True),
        },
        **security,
    }


def certificate_directory() -> Path:
    data = os.environ.get("XDG_DATA_HOME") or Path.home() / ".local/share"
    return Path(data) / "desktop-agent/certificates"


class Networks:
    def __init__(self, bus: Bus) -> None:
        self._bus = bus

    async def connect(self, request: Mapping[str, object]) -> None:
        """Make a profile and use it. A profile that never worked goes away."""
        name = str(uuid.uuid4())
        files = Files(certificate_directory(), name)
        try:
            await self._activate(request, wireless_profile(request, name, files))
        except (ConnectError, DBusError):
            files.remove()
            raise

    async def _activate(
        self, request: Mapping[str, object], profile: dict[str, dict[str, Variant]]
    ) -> None:
        interface = required(request, "interface", "The network device")
        (device,) = await self._bus.call(
            NM, NM_PATH, NM, "GetDeviceByIpIface", "s", interface
        )

        states: asyncio.Queue[tuple[str, int]] = asyncio.Queue()

        def changed(path: str, body: list[object]) -> None:
            states.put_nowait((path, int(str(body[0]))))

        await self._bus.listen(NM, NM_ACTIVE, "StateChanged", changed)
        connection, active, _ = await self._bus.call(
            NM,
            NM_PATH,
            NM,
            "AddAndActivateConnection2",
            "a{sa{sv}}ooa{sv}",
            profile,
            device,
            "/",
            {},
        )
        while True:
            path, state = await states.get()
            if path != active:
                continue
            if state == NM_ACTIVE_ACTIVATED:
                return
            if state == NM_ACTIVE_DEACTIVATED:
                with contextlib.suppress(DBusError):
                    await self._bus.call(NM, str(connection), NM_CONNECTION, "Delete")
                raise ConnectError("The network did not accept the login")
