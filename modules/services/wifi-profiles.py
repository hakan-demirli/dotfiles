#!/usr/bin/env python3

from __future__ import annotations

import argparse
import base64
import json
import pathlib
import sys

from wifi_networks import (
    Auth,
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


def render_enterprise(auth: Enterprise) -> list[str]:
    lines = [
        "",
        "[802-1x]",
        f"eap={auth.method.value};",
        f"identity={auth.identity}",
        f"password={auth.password}",
        f"phase2-auth={auth.inner_auth.lower()}",
        f"domain-suffix-match={auth.server_domain}",
    ]
    match auth.authority:
        case SystemAuthorities():
            lines.append("system-ca-certs=true")
        case PinnedAuthority(der=der):
            # wpa_supplicant runs in a root directory of its own, so the profile
            # holds the certificate in place of a path to it.
            encoded = base64.b64encode(der).decode()
            lines.append(f"ca-cert=data:;base64,{encoded}")
    return lines


def render_auth(auth: Auth) -> list[str]:
    match auth:
        case Open():
            return []
        case Psk(key=key):
            return [
                "",
                "[wifi-security]",
                "key-mgmt=wpa-psk",
                "auth-alg=open",
                f"psk={key}",
            ]
        case Sae(key=key):
            return ["", "[wifi-security]", "key-mgmt=sae", f"psk={key}"]
        case Enterprise():
            return [
                "",
                "[wifi-security]",
                "key-mgmt=wpa-eap",
                "auth-alg=open",
                *render_enterprise(auth),
            ]


def render(network: Network) -> str:
    lines = [
        "[connection]",
        f"id={network.ssid}",
        f"uuid={network.id}",
        "type=wifi",
    ]
    priority = network.fields.get("priority")
    if priority is not None:
        lines.append(f"autoconnect-priority={priority}")

    lines += [
        "",
        "[wifi]",
        "mode=infrastructure",
        f"ssid={network.ssid}",
        *render_auth(network.auth),
        "",
        "[ipv4]",
        "method=auto",
        "",
        "[ipv6]",
        "addr-gen-mode=default",
        "method=auto",
        "",
        "[proxy]",
        "",
    ]
    return "\n".join(lines)


def main() -> int:
    p = argparse.ArgumentParser()
    p.add_argument("--networks", type=pathlib.Path, required=True)
    p.add_argument("--out-dir", type=pathlib.Path, required=True)
    args = p.parse_args()

    try:
        networks = parse(json.loads(args.networks.read_text()))
    except NetworkError as error:
        raise SystemExit(f"wifi-profiles: {error}") from error

    args.out_dir.mkdir(parents=True, exist_ok=True)
    for network in networks:
        target = args.out_dir / f"{network.id}.nmconnection"
        target.write_text(render(network))
        target.chmod(0o600)

    print("\n".join(sorted(network.id for network in networks)), file=sys.stderr)
    print(f"wifi-profiles: rendered {len(networks)} profiles", file=sys.stderr)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
