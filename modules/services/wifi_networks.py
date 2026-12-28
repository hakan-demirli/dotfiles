#!/usr/bin/env python3

from __future__ import annotations

import enum
import json
import re
import ssl
import sys
from collections.abc import Mapping
from dataclasses import dataclass

SYSTEM_AUTHORITIES = "system"
CERTIFICATE_BEGIN = "-----BEGIN CERTIFICATE-----"
DOMAIN = re.compile(r"(?:[A-Za-z0-9-]+\.)+[A-Za-z0-9-]+")

# An enterprise network without all of these sends its password to any access
# point that has its name.
ENTERPRISE_FIELDS = ("identity", "password", "ca_cert", "server_domain")


class NetworkError(ValueError):
    pass


class EapMethod(enum.Enum):
    PEAP = "peap"
    TTLS = "ttls"


@dataclass(frozen=True)
class Open:
    pass


@dataclass(frozen=True)
class Psk:
    key: str


@dataclass(frozen=True)
class Sae:
    key: str


@dataclass(frozen=True)
class SystemAuthorities:
    pass


@dataclass(frozen=True)
class PinnedAuthority:
    pem: str

    @property
    def der(self) -> bytes:
        return ssl.PEM_cert_to_DER_cert(self.pem)


@dataclass(frozen=True)
class Enterprise:
    method: EapMethod
    identity: str
    password: str
    inner_auth: str
    authority: SystemAuthorities | PinnedAuthority
    server_domain: str


Auth = Open | Psk | Sae | Enterprise


@dataclass(frozen=True)
class Network:
    id: str
    ssid: str
    auth: Auth
    fields: Mapping[str, object]


def text(network_id: str, fields: Mapping[str, object], name: str) -> str:
    value = fields.get(name)
    if not isinstance(value, str) or not value:
        raise NetworkError(f"network {network_id} is missing its {name}")
    return value


def parse_authority(
    network_id: str, fields: Mapping[str, object]
) -> SystemAuthorities | PinnedAuthority:
    value = text(network_id, fields, "ca_cert").strip()
    if value == SYSTEM_AUTHORITIES:
        return SystemAuthorities()
    if value.count(CERTIFICATE_BEGIN) != 1:
        raise NetworkError(
            f"network {network_id} needs '{SYSTEM_AUTHORITIES}' or one PEM certificate as its ca_cert"
        )
    authority = PinnedAuthority(value + "\n")
    try:
        ssl.create_default_context(cadata=authority.pem)
    except (ssl.SSLError, ValueError) as error:
        raise NetworkError(
            f"network {network_id} has an invalid ca_cert: {error}"
        ) from error
    return authority


def parse_server_domain(network_id: str, fields: Mapping[str, object]) -> str:
    value = text(network_id, fields, "server_domain")
    if DOMAIN.fullmatch(value) is None:
        raise NetworkError(
            f"network {network_id} has an invalid server_domain {value!r}"
        )
    return value


def parse_auth(network_id: str, fields: Mapping[str, object]) -> Auth:
    match fields.get("auth"):
        case "open":
            return Open()
        case "psk":
            return Psk(text(network_id, fields, "psk"))
        case "sae":
            return Sae(text(network_id, fields, "psk"))
        case "eap-peap" | "eap-ttls" as auth:
            return Enterprise(
                method=EapMethod(auth.removeprefix("eap-")),
                identity=text(network_id, fields, "identity"),
                password=text(network_id, fields, "password"),
                inner_auth=str(fields.get("inner_auth", "mschapv2")),
                authority=parse_authority(network_id, fields),
                server_domain=parse_server_domain(network_id, fields),
            )
        case auth:
            raise NetworkError(f"network {network_id} has unsupported auth {auth!r}")


def parse(document: Mapping[str, object]) -> list[Network]:
    networks = document.get("networks")
    if not isinstance(networks, dict) or not networks:
        raise NetworkError("the secrets document declares no networks")
    return [
        Network(
            id=network_id,
            ssid=text(network_id, fields, "ssid"),
            auth=parse_auth(network_id, fields),
            fields=fields,
        )
        for network_id, fields in networks.items()
    ]


def check_encrypted(document: Mapping[str, object]) -> None:
    """Check what an encrypted document shows, which is the names of its fields."""
    networks = document.get("networks")
    if not isinstance(networks, dict) or not networks:
        raise NetworkError("the secrets document declares no networks")
    problems = []
    for network_id, fields in networks.items():
        missing = [name for name in ENTERPRISE_FIELDS if name not in fields]
        if missing and len(missing) < len(ENTERPRISE_FIELDS):
            problems.append(f"network {network_id} is missing its {', '.join(missing)}")
    if problems:
        raise NetworkError("\n".join(problems))


def main() -> int:
    try:
        check_encrypted(json.load(sys.stdin))
    except NetworkError as error:
        raise SystemExit(f"wifi-networks: {error}") from error
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
