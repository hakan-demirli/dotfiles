#!/usr/bin/env python3

import argparse
import errno
import fcntl
import json
import logging
import os
import re
import selectors
import signal
import socket
import subprocess
import sys
import time
from collections.abc import Iterator
from contextlib import ExitStack, contextmanager
from dataclasses import dataclass
from pathlib import Path
from typing import Any

LOG = logging.getLogger("auto_refresh")

RUNTIME_DIR = Path(os.environ.get("XDG_RUNTIME_DIR", f"/run/user/{os.getuid()}"))
POWER_SUPPLY_ROOT = Path(
    os.environ.get("AUTO_REFRESH_POWER_SUPPLY_ROOT", "/sys/class/power_supply")
)
MONITOR_UPDATE_LOCK = RUNTIME_DIR / "hypr-monitor-update.lock"

MODE_RE = re.compile(r"^(\d+)x(\d+)@([\d.]+)Hz$")
BUILT_IN_CONNECTORS = ("eDP-", "DSI-", "LVDS-", "DPI-")
RATE_TOLERANCE = 0.1
POLICIES = ("auto", "min", "max")
HYPRLAND_TRIGGERS = frozenset({"monitoradded", "configreloaded"})
NETLINK_KOBJECT_UEVENT = 15
UEVENT_KERNEL_GROUP = 1
SETTLE_SECONDS = 0.2


class AutoRefreshError(RuntimeError):
    pass


@dataclass(frozen=True)
class Mode:
    width: int
    height: int
    rate: float
    value: str


@dataclass(frozen=True)
class RefreshStatus:
    policy: str
    monitor: str
    current_rate: float
    target_rate: float | None
    min_rate: float
    max_rate: float
    available_rates: tuple[float, ...]
    external_power: bool | None
    power_error: str | None


def parse_args() -> argparse.Namespace:
    parser = argparse.ArgumentParser(
        prog="auto_refresh",
        description="Manage the built-in Hyprland display refresh-rate policy.",
    )
    parser.add_argument(
        "command",
        nargs="?",
        default="daemon",
        choices=("daemon", *POLICIES, "status", "json", "waybar"),
        help="Run the daemon, select a policy, or print status (default: daemon).",
    )
    parser.add_argument(
        "--monitor",
        help="Monitor connector to manage "
        "(defaults to the first eDP-*, DSI-*, LVDS-* or DPI-* output).",
    )
    parser.add_argument(
        "--min-rate",
        type=float,
        help="Refresh rate for the min policy and for auto on battery "
        "(defaults to the lowest native mode).",
    )
    parser.add_argument(
        "--max-rate",
        type=float,
        help="Refresh rate for the max policy and for auto on AC "
        "(defaults to the highest native mode).",
    )
    parser.add_argument(
        "--once",
        action="store_true",
        help="Reconcile the current policy once and exit instead of running the daemon.",
    )
    parser.add_argument(
        "--dry-run",
        action="store_true",
        help="Show the desired change without applying it.",
    )
    return parser.parse_args()


def read_text(path: Path) -> str | None:
    try:
        return path.read_text().strip()
    except OSError:
        return None


def instance_path(suffix: str) -> Path:
    signature = os.environ.get("HYPRLAND_INSTANCE_SIGNATURE", "default")
    safe_signature = re.sub(r"[^A-Za-z0-9_.-]", "_", signature)
    return RUNTIME_DIR / f"auto_refresh-{safe_signature}.{suffix}"


def policy_path() -> Path:
    return instance_path("policy")


def read_policy() -> str:
    policy = read_text(policy_path())
    return policy if policy in POLICIES else "auto"


def write_policy(policy: str) -> None:
    path = policy_path()
    temporary = path.with_name(f".{path.name}.{os.getpid()}.tmp")
    try:
        path.parent.mkdir(parents=True, exist_ok=True)
        temporary.write_text(f"{policy}\n")
        os.replace(temporary, path)
    except OSError as e:
        raise AutoRefreshError(f"cannot write refresh policy to {path}: {e}") from e
    finally:
        temporary.unlink(missing_ok=True)


def external_power_online() -> bool:
    states = []
    try:
        supplies = sorted(POWER_SUPPLY_ROOT.iterdir())
    except OSError as e:
        raise AutoRefreshError(f"cannot read {POWER_SUPPLY_ROOT}: {e}") from e

    for supply in supplies:
        supply_type = read_text(supply / "type")
        if not supply_type or supply_type.casefold() == "battery":
            continue

        online = read_text(supply / "online")
        if online in {"0", "1"}:
            states.append(online == "1")

    if not states:
        raise AutoRefreshError("no external power supply with an online state found")

    return any(states)


def run_hyprctl(*args: str) -> str:
    try:
        result = subprocess.run(
            ["hyprctl", *args],
            check=False,
            capture_output=True,
            text=True,
            timeout=5,
        )
    except (FileNotFoundError, subprocess.TimeoutExpired) as e:
        raise AutoRefreshError(f"hyprctl {' '.join(args)} failed: {e}") from e

    output = result.stdout.strip()
    error = result.stderr.strip()
    if result.returncode != 0 or output.casefold().startswith("error"):
        detail = output or error or f"exit status {result.returncode}"
        raise AutoRefreshError(f"hyprctl {' '.join(args)} failed: {detail}")
    return output


def monitors() -> list[dict[str, Any]]:
    try:
        value = json.loads(run_hyprctl("-j", "monitors"))
    except json.JSONDecodeError as e:
        raise AutoRefreshError(f"hyprctl returned invalid monitor JSON: {e}") from e

    if not isinstance(value, list):
        raise AutoRefreshError("hyprctl monitor JSON is not a list")
    return value


def select_monitor(name: str | None) -> dict[str, Any]:
    available = monitors()
    if name:
        selected = next((item for item in available if item.get("name") == name), None)
    else:
        selected = next(
            (
                item
                for item in available
                if str(item.get("name", "")).startswith(BUILT_IN_CONNECTORS)
            ),
            None,
        )

    if selected is None:
        target = name or "a built-in display output"
        raise AutoRefreshError(f"could not find {target}")
    return selected


def native_modes(monitor: dict[str, Any]) -> list[Mode]:
    parsed = []
    for value in monitor.get("availableModes", []):
        match = MODE_RE.fullmatch(str(value))
        if match is None:
            continue
        width, height, rate = match.groups()
        parsed.append(
            Mode(
                width=int(width),
                height=int(height),
                rate=float(rate),
                value=f"{width}x{height}@{rate}",
            )
        )

    if not parsed:
        raise AutoRefreshError(
            f"monitor {monitor.get('name', '<unknown>')} has no parseable modes"
        )

    native_size = max(
        (mode.width * mode.height, mode.width, mode.height) for mode in parsed
    )
    return [
        mode
        for mode in parsed
        if (mode.width * mode.height, mode.width, mode.height) == native_size
    ]


def desired_mode(
    available: list[Mode], requested_rate: float | None, *, highest: bool
) -> Mode:
    if requested_rate is None:
        key = max if highest else min
        return key(available, key=lambda mode: mode.rate)

    selected = min(available, key=lambda mode: abs(mode.rate - requested_rate))
    if abs(selected.rate - requested_rate) > RATE_TOLERANCE:
        rates = ", ".join(f"{mode.rate:g}" for mode in available)
        raise AutoRefreshError(
            f"requested {requested_rate:g}Hz is unavailable; native rates: {rates}"
        )
    return selected


def desired_policy_mode(
    available: list[Mode],
    policy: str,
    args: argparse.Namespace,
    *,
    external_power: bool | None,
) -> Mode:
    if policy == "auto":
        if external_power is None:
            raise AutoRefreshError(
                "cannot resolve the auto policy without power status"
            )
        highest = external_power
    else:
        highest = policy == "max"
    return desired_mode(
        available,
        args.max_rate if highest else args.min_rate,
        highest=highest,
    )


def format_rate(rate: float) -> str:
    rounded = round(rate)
    return str(rounded) if abs(rate - rounded) <= RATE_TOLERANCE else f"{rate:g}"


def monitor_lua(monitor: dict[str, Any], mode: Mode) -> str:
    name = json.dumps(str(monitor["name"]))
    mode_value = json.dumps(mode.value)
    position = json.dumps(f"{monitor.get('x', 0)}x{monitor.get('y', 0)}")
    scale = float(monitor.get("scale", 1))
    transform = int(monitor.get("transform", 0))
    return (
        f"hl.monitor({{ output = {name}, mode = {mode_value}, "
        f"position = {position}, scale = {scale:g}, transform = {transform} }})"
    )


@contextmanager
def monitor_update_lock() -> Iterator[None]:
    RUNTIME_DIR.mkdir(parents=True, exist_ok=True)
    with MONITOR_UPDATE_LOCK.open("a+") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        yield


def verify_rate(name: str, target: float) -> None:
    for _ in range(10):
        current = select_monitor(name)
        if abs(float(current.get("refreshRate", 0)) - target) <= RATE_TOLERANCE:
            return
        time.sleep(0.1)
    raise AutoRefreshError(f"monitor {name} did not switch to {target:g}Hz")


def reconcile(
    args: argparse.Namespace,
    *,
    requested_policy: str | None = None,
    persist: bool = False,
    announce: bool = False,
) -> None:
    with monitor_update_lock():
        policy = requested_policy or read_policy()
        monitor = select_monitor(args.monitor)
        available = native_modes(monitor)
        online = external_power_online() if policy == "auto" else None
        mode = desired_policy_mode(
            available,
            policy,
            args,
            external_power=online,
        )

        if persist:
            write_policy(policy)

        name = str(monitor["name"])
        current_rate = float(monitor.get("refreshRate", 0))
        lua = monitor_lua(monitor, mode)
        reason = (
            f"auto ({'AC' if online else 'battery'})"
            if policy == "auto"
            else f"fixed {format_rate(mode.rate)}Hz"
        )

        if abs(current_rate - mode.rate) <= RATE_TOLERANCE:
            if announce or args.dry_run:
                LOG.info("%s: %s already at %gHz", reason, name, current_rate)
            return

        if args.dry_run:
            LOG.info(
                "%s: would switch %s from %gHz to %gHz",
                reason,
                name,
                current_rate,
                mode.rate,
            )
            print(lua)
            return

        run_hyprctl("eval", lua)
        if not monitor.get("dpmsStatus", True):
            if announce:
                LOG.info(
                    "%s: queued %gHz for DPMS-off monitor %s",
                    reason,
                    mode.rate,
                    name,
                )
            return

        verify_rate(name, mode.rate)
        LOG.info(
            "%s: switched %s from %gHz to %gHz",
            reason,
            name,
            current_rate,
            mode.rate,
        )


def refresh_status(args: argparse.Namespace) -> RefreshStatus:
    with monitor_update_lock():
        policy = read_policy()
        monitor = select_monitor(args.monitor)
        available = native_modes(monitor)

        power_error = None
        try:
            online = external_power_online()
        except AutoRefreshError as e:
            online = None
            power_error = str(e)

        target = None
        if policy != "auto" or online is not None:
            target = desired_policy_mode(
                available,
                policy,
                args,
                external_power=online,
            ).rate

        return RefreshStatus(
            policy=policy,
            monitor=str(monitor["name"]),
            current_rate=float(monitor.get("refreshRate", 0)),
            target_rate=target,
            min_rate=desired_policy_mode(
                available, "min", args, external_power=online
            ).rate,
            max_rate=desired_policy_mode(
                available, "max", args, external_power=online
            ).rate,
            available_rates=tuple(sorted({mode.rate for mode in available})),
            external_power=online,
            power_error=power_error,
        )


def policy_label(status: RefreshStatus) -> str:
    if status.policy == "auto":
        return "Auto"
    rate = status.max_rate if status.policy == "max" else status.min_rate
    return f"Fixed {format_rate(rate)} Hz"


def print_status(args: argparse.Namespace) -> None:
    status = refresh_status(args)
    policy = policy_label(status)
    power = (
        "AC"
        if status.external_power is True
        else "battery"
        if status.external_power is False
        else "unknown"
    )
    target = (
        f"{format_rate(status.target_rate)} Hz"
        if status.target_rate is not None
        else "unknown"
    )
    rates = ", ".join(format_rate(rate) for rate in status.available_rates)

    print(f"Policy          : {policy}")
    print(f"Monitor         : {status.monitor}")
    print(f"Power           : {power}")
    print(f"Current         : {format_rate(status.current_rate)} Hz")
    print(f"Target          : {target}")
    print(f"Native rates    : {rates} Hz")
    if status.power_error:
        print(f"Power detection : {status.power_error}")


def print_json(args: argparse.Namespace) -> None:
    try:
        status = refresh_status(args)
    except AutoRefreshError as e:
        print(json.dumps({"error": str(e)}))
        return

    print(
        json.dumps(
            {
                "policy": status.policy,
                "current": status.current_rate,
                "min": status.min_rate,
                "max": status.max_rate,
            }
        )
    )


def print_waybar(args: argparse.Namespace) -> None:
    try:
        status = refresh_status(args)
    except AutoRefreshError as e:
        print(json.dumps({"text": "", "class": "hidden", "tooltip": str(e)}))
        return

    if status.max_rate - status.min_rate <= RATE_TOLERANCE:
        print(json.dumps({"text": "", "class": "hidden"}))
        return

    current = format_rate(status.current_rate)
    text = f"󰍹\n{current}Hz"
    if status.policy == "auto":
        css_class = "auto" if status.target_rate is not None else "error"
    else:
        css_class = f"manual-{status.policy}"

    power = (
        "AC"
        if status.external_power is True
        else "battery"
        if status.external_power is False
        else "unknown"
    )
    target = (
        format_rate(status.target_rate) if status.target_rate is not None else "unknown"
    )
    tooltip = (
        f"Refresh policy: {policy_label(status)}\n"
        f"Current: {current} Hz\n"
        f"Target: {target} Hz\n"
        f"Power: {power}"
    )
    if status.power_error:
        tooltip += f"\n{status.power_error}"

    print(json.dumps({"text": text, "class": css_class, "tooltip": tooltip}))


def acquire_daemon_lock() -> Any | None:
    path = instance_path("lock")
    RUNTIME_DIR.mkdir(parents=True, exist_ok=True)
    lock = path.open("a+")
    try:
        fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
    except BlockingIOError:
        lock.close()
        return None
    return lock


def hyprland_events() -> socket.socket:
    signature = os.environ.get("HYPRLAND_INSTANCE_SIGNATURE")
    if not signature:
        raise AutoRefreshError("HYPRLAND_INSTANCE_SIGNATURE is not set")

    path = RUNTIME_DIR / "hypr" / signature / ".socket2.sock"
    events = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
    try:
        events.connect(str(path))
    except OSError as e:
        events.close()
        raise AutoRefreshError(f"cannot connect to {path}: {e}") from e
    return events


def kernel_uevents() -> socket.socket:
    events = socket.socket(socket.AF_NETLINK, socket.SOCK_DGRAM, NETLINK_KOBJECT_UEVENT)
    try:
        events.bind((0, UEVENT_KERNEL_GROUP))
    except OSError as e:
        events.close()
        raise AutoRefreshError(f"cannot listen for kernel uevents: {e}") from e
    return events


def is_hyprland_trigger(line: bytes) -> bool:
    return line.decode(errors="replace").partition(">>")[0] in HYPRLAND_TRIGGERS


def is_external_power_uevent(message: bytes) -> bool:
    fields = {}
    for field in message.decode(errors="replace").split("\0"):
        key, separator, value = field.partition("=")
        if separator:
            fields[key] = value
    return (
        fields.get("SUBSYSTEM") == "power_supply"
        and fields.get("POWER_SUPPLY_TYPE") != "Battery"
    )


def changes(
    hyprland: socket.socket, uevents: socket.socket, wakeup: socket.socket
) -> Iterator[None]:
    pending = b""
    changed = False
    with selectors.DefaultSelector() as selector:
        for source in (hyprland, uevents, wakeup):
            selector.register(source, selectors.EVENT_READ)

        while True:
            ready = selector.select(SETTLE_SECONDS if changed else None)
            if not ready:
                changed = False
                yield
                continue

            for key, _ in ready:
                if key.fileobj is wakeup:
                    return
                if key.fileobj is uevents:
                    try:
                        changed |= is_external_power_uevent(uevents.recv(65536))
                    except OSError as e:
                        if e.errno != errno.ENOBUFS:
                            raise
                        changed = True
                    continue

                try:
                    chunk = hyprland.recv(4096)
                except OSError as e:
                    LOG.error("hyprland event socket failed: %s", e)
                    return
                if not chunk:
                    LOG.info("hyprland closed its event socket")
                    return
                *lines, pending = (pending + chunk).split(b"\n")
                changed |= any(is_hyprland_trigger(line) for line in lines)


def reconcile_logged(args: argparse.Namespace, *, announce: bool = False) -> None:
    try:
        reconcile(args, announce=announce)
    except AutoRefreshError as e:
        LOG.error("%s", e)


def daemon(args: argparse.Namespace) -> int:
    lock = acquire_daemon_lock()
    if lock is None:
        LOG.info("auto_refresh is already running for this Hyprland session")
        return 0

    with lock, ExitStack() as stack:
        try:
            hyprland = stack.enter_context(hyprland_events())
            uevents = stack.enter_context(kernel_uevents())
        except AutoRefreshError as e:
            LOG.error("%s", e)
            return 1

        wakeup, wakeup_writer = (
            stack.enter_context(end) for end in socket.socketpair()
        )
        wakeup_writer.setblocking(False)
        for signum in (signal.SIGINT, signal.SIGTERM):
            signal.signal(signum, lambda _signum, _frame: None)
        previous_wakeup = signal.set_wakeup_fd(wakeup_writer.fileno())
        stack.callback(signal.set_wakeup_fd, previous_wakeup)

        LOG.info("started")
        reconcile_logged(args, announce=True)
        for _ in changes(hyprland, uevents, wakeup):
            reconcile_logged(args)

    LOG.info("stopped")
    return 0


def main() -> int:
    logging.basicConfig(
        level=logging.INFO,
        format="%(asctime)s %(levelname)s %(message)s",
    )
    args = parse_args()

    if args.command == "json":
        print_json(args)
        return 0

    if args.command == "waybar":
        print_waybar(args)
        return 0

    if args.command == "status":
        try:
            print_status(args)
        except AutoRefreshError as e:
            LOG.error("%s", e)
            return 1
        return 0

    if args.command in POLICIES:
        try:
            reconcile(
                args,
                requested_policy=args.command,
                persist=not args.dry_run,
                announce=True,
            )
        except AutoRefreshError as e:
            LOG.error("%s", e)
            return 1
        return 0

    if args.once or args.dry_run:
        try:
            reconcile(args, announce=True)
        except AutoRefreshError as e:
            LOG.error("%s", e)
            return 1
        return 0

    return daemon(args)


if __name__ == "__main__":
    sys.exit(main())
