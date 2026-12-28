#!/usr/bin/env python3

from __future__ import annotations

import argparse
import json
import os
import pathlib
import ssl
import subprocess
import sys
import tempfile
import uuid

MANAGED_PREFIX = "wifi-profiles-"
HIDDEN = "<hidden>"
NAMESPACE = uuid.UUID("3f18f0d8-6b9d-4803-828f-37036e00b2c4")
SSID = "802-11-wireless.ssid"
KEY_MGMT = "802-11-wireless-security.key-mgmt"
PSK = "802-11-wireless-security.psk"
EAP = "802-1x.eap"
IDENTITY = "802-1x.identity"
PASSWORD = "802-1x.password"
INNER_AUTH = "802-1x.phase2-auth"
CA_CERT = "802-1x.ca-cert"
SYSTEM_CA_CERTS = "802-1x.system-ca-certs"
SERVER_DOMAIN = "802-1x.domain-suffix-match"
FIELDS = (
    SSID,
    KEY_MGMT,
    PSK,
    EAP,
    IDENTITY,
    PASSWORD,
    INNER_AUTH,
    CA_CERT,
    SYSTEM_CA_CERTS,
    SERVER_DOMAIN,
)


def nmcli(*args: str) -> list[str]:
    return subprocess.run(
        ["nmcli", "--escape", "no", "--terse", *args],
        check=True,
        capture_output=True,
        text=True,
    ).stdout.splitlines()


def profiles() -> list[tuple[str, bool]]:
    found = []
    for line in nmcli("--fields", "UUID,TYPE,FILENAME", "connection", "show"):
        profile_uuid, kind, filename = line.split(":", 2)
        if kind == "802-11-wireless":
            managed = pathlib.PurePath(filename).name.startswith(MANAGED_PREFIX)
            found.append((profile_uuid, managed))
    return found


def read(profile_uuid: str, secrets: bool) -> dict[str, str]:
    args = ["--fields", ",".join(FIELDS), "connection", "show", "uuid", profile_uuid]
    if secrets:
        args.insert(0, "--show-secrets")
    fields = {}
    for line in nmcli(*args):
        name, _, value = line.partition(":")
        if name in FIELDS:
            fields[name] = value
    return fields


def certificate(fields: dict[str, str]) -> str:
    if fields.get(SYSTEM_CA_CERTS) == "yes":
        return "system"
    value = fields.get(CA_CERT, "")
    if not value or value == HIDDEN:
        return ""
    try:
        if value.startswith("/"):
            data = pathlib.Path(value).read_bytes()
        else:
            data = bytes.fromhex(value)
    # A certificate can also be on a smart card, which has no copy to print.
    except (OSError, ValueError):
        return ""
    if data.startswith(b"-----BEGIN"):
        return data.decode()
    return ssl.DER_cert_to_PEM_cert(data)


def network(fields: dict[str, str]) -> dict[str, str] | None:
    key_mgmt = fields.get(KEY_MGMT, "")
    if not key_mgmt:
        return {"auth": "open", "ssid": fields[SSID]}
    if key_mgmt in ("wpa-psk", "sae"):
        auth = "psk" if key_mgmt == "wpa-psk" else "sae"
        return {"auth": auth, "ssid": fields[SSID], "psk": fields.get(PSK, "")}
    eap = fields.get(EAP, "").split(",")[0]
    if key_mgmt != "wpa-eap" or eap not in ("peap", "ttls"):
        return None
    entry = {
        "auth": f"eap-{eap}",
        "ssid": fields[SSID],
        "identity": fields.get(IDENTITY, ""),
        "password": fields.get(PASSWORD, ""),
        "ca_cert": certificate(fields),
        "server_domain": fields.get(SERVER_DOMAIN, ""),
    }
    if fields.get(INNER_AUTH):
        entry["inner_auth"] = fields[INNER_AUTH]
    return entry


def untracked(secrets: bool) -> dict[str, dict[str, str]]:
    managed_ssids = set()
    candidates = []
    for profile_uuid, managed in profiles():
        fields = read(profile_uuid, secrets and not managed)
        if managed:
            managed_ssids.add(fields[SSID])
        else:
            candidates.append(fields)

    networks = {}
    for fields in candidates:
        entry = network(fields)
        if entry is None or entry["ssid"] in managed_ssids:
            continue
        networks.setdefault(str(uuid.uuid5(NAMESPACE, entry["ssid"])), entry)
    return networks


def render(networks: dict[str, dict[str, str]]) -> str:
    blocks = []
    for network_id, entry in sorted(networks.items(), key=lambda item: item[1]["ssid"]):
        missing = [key for key, value in entry.items() if value == ""]
        if missing:
            print(
                f"wifi-untracked: {entry['ssid']} has no stored {', '.join(missing)}",
                file=sys.stderr,
            )
            continue
        lines = [f"    {network_id}:"]
        lines += [
            f"        {key}: {json.dumps(value, ensure_ascii=False)}"
            for key, value in entry.items()
        ]
        blocks.append("\n".join(lines) + "\n\n")
    return "".join(blocks)


def write_metrics(path: pathlib.Path, host: str, count: int) -> None:
    text = (
        "# HELP fleet_wifi_untracked_networks Wi-Fi networks on the host that the SOPS document does not declare.\n"
        "# TYPE fleet_wifi_untracked_networks gauge\n"
        f"fleet_wifi_untracked_networks{{host={json.dumps(host)}}} {count}\n"
    )
    fd, staged = tempfile.mkstemp(dir=path.parent, prefix=f"{path.name}.")
    with os.fdopen(fd, "w") as f:
        f.write(text)
    os.chmod(staged, 0o644)
    os.replace(staged, path)


def main() -> int:
    p = argparse.ArgumentParser(
        prog="wifi-untracked",
        description="Print the Wi-Fi networks of this host that secrets/wifi/networks.yaml does not declare.",
    )
    p.add_argument(
        "--metrics",
        type=pathlib.Path,
        help="write the count as a node_exporter textfile",
    )
    p.add_argument("--host", help="host label of the metric")
    args = p.parse_args()

    if args.metrics is None:
        sys.stdout.write(render(untracked(secrets=True)))
        return 0

    if not args.host:
        p.error("--metrics requires --host")
    write_metrics(args.metrics, args.host, len(untracked(secrets=False)))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
