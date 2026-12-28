#!/usr/bin/env python3

from __future__ import annotations

import argparse
import json
import pathlib
import re
import sys

from wifi_networks import (
    Enterprise,
    Network,
    NetworkError,
    Open,
    PinnedAuthority,
    Psk,
    Sae,
    SystemAuthorities,
    parse,
)

NETIFD_IFACE = "wwan"
SYSTEM_CERTIFICATES = "/etc/ssl/certs/ca-certificates.crt"
PINNED_CERTIFICATES = "/etc/ssl/wifi"
RADIO_EXPANSION = {
    "radio0": ["radio0"],
    "radio1": ["radio1"],
    "any": ["radio0", "radio1"],
}
MARKER = "# === GENERATED STA wifi-iface BLOCKS (from secrets/wifi/networks.yaml) ==="


def slug(s: str) -> str:
    s = re.sub(r"[^A-Za-z0-9]+", "_", s).strip("_").lower()
    return s or "net"


def quote(s: object) -> str:
    return "'" + str(s).replace("'", "'\\''") + "'"


def resolve(networks: list[Network]) -> list[dict]:
    resolved: list[dict] = []
    for network in networks:
        radio = network.fields.get("uplink_radio")
        if radio is None:
            continue

        if radio not in RADIO_EXPANSION:
            raise SystemExit(
                f"wifi-to-uci: uplink {network.id} has invalid radio {radio!r}"
            )

        autostart = network.fields.get("uplink_autostart", False)
        if not isinstance(autostart, bool):
            raise SystemExit(
                f"wifi-to-uci: uplink {network.id} has non-boolean uplink_autostart"
            )
        radios = RADIO_EXPANSION[radio]
        if autostart and len(radios) != 1:
            raise SystemExit(
                f"wifi-to-uci: autostart uplink {network.id} must select one radio"
            )

        resolved.append(
            {
                "ssid": network.ssid,
                "auth": network.auth,
                "radios": radios,
                "priority": int(network.fields.get("uplink_priority", 50)),
                "autostart": autostart,
            }
        )

    resolved.sort(key=lambda entry: (-entry["priority"], entry["ssid"]))
    autostart = [entry for entry in resolved if entry["autostart"]]
    if len(autostart) != 1:
        raise SystemExit(
            f"wifi-to-uci: expected exactly one autostart uplink, found {len(autostart)}"
        )
    return resolved


def certificate_path(entry: dict) -> str:
    match entry["auth"].authority:
        # With ca_cert_usesystem, a router that lacks the file connects without
        # a check. A path to a file that is absent stops the connection.
        case SystemAuthorities():
            return SYSTEM_CERTIFICATES
        case PinnedAuthority():
            return f"{PINNED_CERTIFICATES}/{slug(entry['ssid'])}.pem"


def emit_wireless(entry: dict, radio: str, section: str, enabled: bool) -> list[str]:
    out = [
        f"config wifi-iface {quote(section)}",
        f"\toption device {quote(radio)}",
        "\toption mode 'sta'",
        f"\toption network {quote(NETIFD_IFACE)}",
        f"\toption ssid {quote(entry['ssid'])}",
    ]

    match entry["auth"]:
        case Psk(key=key):
            out.append("\toption encryption 'psk2'")
            out.append(f"\toption key {quote(key)}")
        case Sae(key=key):
            out.append("\toption encryption 'sae'")
            out.append(f"\toption key {quote(key)}")
            out.append("\toption ieee80211w '2'")
        case Enterprise() as auth:
            out.append("\toption encryption 'wpa2'")
            out.append(f"\toption eap_type {quote(auth.method.value)}")
            out.append(f"\toption auth {quote(auth.inner_auth.upper())}")
            out.append(f"\toption identity {quote(auth.identity)}")
            out.append(f"\toption password {quote(auth.password)}")
            out.append(f"\toption ca_cert {quote(certificate_path(entry))}")
            out.append(f"\tlist domain_suffix_match {quote(auth.server_domain)}")
        case Open():
            out.append("\toption encryption 'none'")

    out.append(f"\toption disabled {quote(0 if enabled else 1)}")
    return out


def emit_uplink(entry: dict, radio: str) -> list[str]:
    return [
        "config uplink",
        f"\toption device {quote(radio)}",
        f"\toption ssid {quote(entry['ssid'])}",
        "\toption bssid ''",
        "\toption enabled '1'",
    ]


def travelmate_global(radios: list[str]) -> list[str]:
    return [
        "config travelmate 'global'",
        "\toption trm_enabled '1'",
        f"\toption trm_iface {quote(NETIFD_IFACE)}",
        "\toption trm_captive '1'",
        "\toption trm_proactive '0'",
        "\toption trm_autoadd '0'",
        "\toption trm_maxretry '5'",
        "\toption trm_maxwait '30'",
        "\toption trm_minquality '35'",
        f"\toption trm_radio {quote(' '.join(radios))}",
        "\toption trm_debug '0'",
        "",
    ]


def station(entry: dict, radio: str) -> str:
    return f"sta_{slug(entry['ssid'])}_{radio[-1]}"


def render(networks: list[Network], active: str | None) -> tuple[str, str]:
    entries = resolve(networks)
    if not entries:
        raise SystemExit("wifi-to-uci: no network declares an uplink_radio")

    sections = {station(entry, radio) for entry in entries for radio in entry["radios"]}
    if active not in sections:
        active = next(
            station(entry, entry["radios"][0])
            for entry in entries
            if entry["autostart"]
        )

    wireless_lines: list[str] = []
    trm_uplinks: list[str] = []

    for entry in entries:
        for radio in entry["radios"]:
            section = station(entry, radio)
            wireless_lines.extend(
                emit_wireless(entry, radio, section, section == active)
            )
            wireless_lines.append("")
            trm_uplinks.extend(emit_uplink(entry, radio))
            trm_uplinks.append("")

    wireless = MARKER + "\n" + "\n".join(wireless_lines).rstrip() + "\n"
    radios = sorted({radio for entry in entries for radio in entry["radios"]})
    travelmate = (
        "\n".join(travelmate_global(radios))
        + "\n"
        + "\n".join(trm_uplinks).rstrip()
        + "\n"
    )
    return wireless, travelmate


def write_certificates(networks: list[Network], root: pathlib.Path) -> None:
    for entry in resolve(networks):
        match entry["auth"]:
            case Enterprise(authority=PinnedAuthority(pem=pem)):
                target = root / certificate_path(entry).lstrip("/")
                target.parent.mkdir(parents=True, exist_ok=True)
                target.write_text(pem)
                target.chmod(0o644)


def main() -> int:
    p = argparse.ArgumentParser()
    p.add_argument("--networks", type=pathlib.Path, required=True)
    p.add_argument("--wireless-out", type=pathlib.Path, required=True)
    p.add_argument("--travelmate-out", type=pathlib.Path, required=True)
    p.add_argument("--certificates-root", type=pathlib.Path, required=True)
    p.add_argument("--active", help="station section to enable, if it still exists")
    args = p.parse_args()

    try:
        networks = parse(json.loads(args.networks.read_text()))
    except NetworkError as error:
        raise SystemExit(f"wifi-to-uci: {error}") from error

    wireless, travelmate = render(networks, args.active)
    args.wireless_out.write_text(wireless)
    args.travelmate_out.write_text(travelmate)
    write_certificates(networks, args.certificates_root)
    print(f"wifi-to-uci: rendered {len(resolve(networks))} uplinks", file=sys.stderr)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
