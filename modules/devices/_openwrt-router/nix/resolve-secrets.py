#!/usr/bin/env python3

from __future__ import annotations

import argparse
import json
import pathlib
import re
import subprocess

KINDS = {
    "mac": (
        re.compile(r"(?:[0-9a-fA-F]{2}:){5}[0-9a-fA-F]{2}"),
        "a MAC address",
    ),
    "wifi-password": (
        re.compile(r"[\x20-\x26\x28-\x7e]{32,63}"),
        "32 to 63 printable ASCII characters without a single quote",
    ),
}


def read(repo: pathlib.Path, source: str, path: list[str]) -> str:
    file = repo / source
    result = subprocess.run(
        [
            "sops",
            "--config",
            str(file.parent / ".sops.yaml"),
            "--decrypt",
            "--extract",
            "".join(f"[{json.dumps(key)}]" for key in path),
            str(file),
        ],
        capture_output=True,
        text=True,
        check=False,
    )
    if result.returncode != 0:
        raise SystemExit(
            f"resolve-secrets: could not read {'.'.join(path)} from {source}: {result.stderr.strip()}"
        )
    return result.stdout.rstrip("\n")


def main() -> int:
    p = argparse.ArgumentParser()
    p.add_argument("--repo", type=pathlib.Path, required=True)
    p.add_argument("--secrets", type=pathlib.Path, required=True)
    p.add_argument("--root", type=pathlib.Path, required=True)
    args = p.parse_args()

    for entry in json.loads(args.secrets.read_text())["tokens"]:
        value = read(args.repo, entry["source"], entry["path"])
        pattern, description = KINDS[entry["kind"]]
        if not pattern.fullmatch(value):
            raise SystemExit(
                f"resolve-secrets: {'.'.join(entry['path'])} in {entry['source']} must be {description}"
            )

        target = args.root / entry["file"]
        text = target.read_text()
        if text.count(entry["token"]) != 1:
            raise SystemExit(
                f"resolve-secrets: expected one {entry['token']} in {entry['file']}"
            )
        target.write_text(text.replace(entry["token"], value))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
