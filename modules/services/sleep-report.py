#!/usr/bin/env python3

import argparse
import json
import os
import re
import socket
import struct
import sys
import time
from dataclasses import asdict, dataclass
from pathlib import Path

PROGRAM = "sleep-report"
STATE_FILE = Path("/run/sleep-report/state.json")
JOURNAL_SOCKET = "/run/systemd/journal/socket"

POWER_SUPPLY = Path("/sys/class/power_supply")
WAKEUP_SOURCES = Path("/sys/class/wakeup")
SUSPEND_STATS = Path("/sys/power/suspend_stats")
WAKEUP_IRQ = Path("/sys/power/pm_wakeup_irq")
QCOM_STATS = Path("/sys/kernel/debug/qcom_stats")
QCOM_SKIPPED = frozenset({"ddr_stats"})
QCOM_DEEP_STATES = ("aosd", "cxsd", "vmin")
ARCH_TIMER_HZ = 19_200_000

MINIMUM_RATE_SECONDS = 60
PRIORITY_WARNING = 4
PRIORITY_INFO = 6


class SleepReportError(RuntimeError):
    pass


@dataclass(frozen=True)
class Battery:
    capacity: int | None
    energy: int | None
    charge: int | None
    voltage: int | None

    def energy_uwh(self) -> float | None:
        if self.energy is not None:
            return float(self.energy)
        if self.charge is not None and self.voltage is not None:
            return self.charge * self.voltage / 1_000_000
        return None


@dataclass(frozen=True)
class QcomState:
    count: int
    accumulated: int


@dataclass(frozen=True)
class Snapshot:
    boottime: float
    monotonic: float
    batteries: dict[str, Battery]
    external_power: bool
    wakeups: dict[str, int]
    suspend_success: int | None
    suspend_fail: int | None
    qcom: dict[str, QcomState]

    @classmethod
    def from_json(cls, data: dict) -> "Snapshot":
        return cls(
            boottime=float(data["boottime"]),
            monotonic=float(data["monotonic"]),
            batteries={
                name: Battery(**battery) for name, battery in data["batteries"].items()
            },
            external_power=bool(data["external_power"]),
            wakeups={name: int(count) for name, count in data["wakeups"].items()},
            suspend_success=data["suspend_success"],
            suspend_fail=data["suspend_fail"],
            qcom={name: QcomState(**state) for name, state in data["qcom"].items()},
        )


def read_text(path: Path) -> str | None:
    try:
        return path.read_text().strip()
    except OSError:
        return None


def read_int(path: Path) -> int | None:
    text = read_text(path)
    try:
        return int(text) if text is not None else None
    except ValueError:
        return None


def system_supplies() -> list[Path]:
    try:
        supplies = sorted(POWER_SUPPLY.iterdir())
    except OSError:
        return []
    return [supply for supply in supplies if read_text(supply / "scope") != "Device"]


def batteries() -> dict[str, Battery]:
    return {
        supply.name: Battery(
            capacity=read_int(supply / "capacity"),
            energy=read_int(supply / "energy_now"),
            charge=read_int(supply / "charge_now"),
            voltage=read_int(supply / "voltage_now"),
        )
        for supply in system_supplies()
        if read_text(supply / "type") == "Battery"
    }


def external_power() -> bool:
    return any(
        read_int(supply / "online") == 1
        for supply in system_supplies()
        if read_text(supply / "type") != "Battery"
    )


def wakeups() -> dict[str, int]:
    counts = {}
    try:
        sources = sorted(WAKEUP_SOURCES.iterdir())
    except OSError:
        return counts
    for source in sources:
        name = read_text(source / "name")
        count = read_int(source / "event_count")
        if name and count is not None:
            counts[name] = counts.get(name, 0) + count
    return counts


def qcom_states() -> dict[str, QcomState]:
    states = {}
    try:
        files = sorted(QCOM_STATS.iterdir())
    except OSError:
        return states
    for path in files:
        if path.name in QCOM_SKIPPED:
            continue
        fields = dict(
            line.split(":", 1)
            for line in (read_text(path) or "").splitlines()
            if ":" in line
        )
        try:
            states[path.name] = QcomState(
                count=int(fields["Count"]),
                accumulated=int(fields["Accumulated Duration"]),
            )
        except (KeyError, ValueError):
            continue
    return states


def snapshot() -> Snapshot:
    return Snapshot(
        boottime=time.clock_gettime(time.CLOCK_BOOTTIME),
        monotonic=time.clock_gettime(time.CLOCK_MONOTONIC),
        batteries=batteries(),
        external_power=external_power(),
        wakeups=wakeups(),
        suspend_success=read_int(SUSPEND_STATS / "success"),
        suspend_fail=read_int(SUSPEND_STATS / "fail"),
        qcom=qcom_states(),
    )


def save(state: Snapshot) -> None:
    STATE_FILE.parent.mkdir(mode=0o700, parents=True, exist_ok=True)
    temporary = STATE_FILE.with_name(f".{STATE_FILE.name}.{os.getpid()}")
    try:
        temporary.write_text(json.dumps(asdict(state)))
        os.replace(temporary, STATE_FILE)
    finally:
        temporary.unlink(missing_ok=True)


def load() -> Snapshot:
    try:
        return Snapshot.from_json(json.loads(STATE_FILE.read_text()))
    except (OSError, ValueError, KeyError, TypeError) as e:
        raise SleepReportError(f"no usable state from before the sleep: {e}") from e
    finally:
        STATE_FILE.unlink(missing_ok=True)


def delta(after: int | None, before: int | None) -> int | None:
    return after - before if after is not None and before is not None else None


def duration(seconds: float) -> str:
    minutes, second = divmod(round(seconds), 60)
    hours, minute = divmod(minutes, 60)
    return f"{hours}:{minute:02d}:{second:02d}"


def field_name(name: str) -> str:
    return re.sub(r"[^A-Z0-9]", "_", name.upper())


def report(action: str, before: Snapshot, after: Snapshot) -> dict[str, str]:
    slept = max(
        0.0, (after.boottime - before.boottime) - (after.monotonic - before.monotonic)
    )
    fields = {
        "SLEEP_ACTION": action,
        "SLEEP_SECONDS": str(round(slept)),
    }

    failures = delta(after.suspend_fail, before.suspend_fail)
    successes = delta(after.suspend_success, before.suspend_success)
    if failures:
        result = "failed"
        fields["SLEEP_FAILED_STEP"] = (
            read_text(SUSPEND_STATS / "last_failed_step") or ""
        )
        fields["SLEEP_FAILED_DEVICE"] = (
            read_text(SUSPEND_STATS / "last_failed_dev") or ""
        )
    elif successes:
        result = "ok"
    else:
        result = "unknown"
    fields["SLEEP_RESULT"] = result

    deep = "unknown"
    deep_seconds = None
    deep_states = [name for name in QCOM_DEEP_STATES if name in after.qcom]
    if deep_states:
        counts = 0
        for name in deep_states:
            state = after.qcom[name]
            previous = before.qcom.get(name, state)
            counts += state.count - previous.count
            seconds = (state.accumulated - previous.accumulated) / ARCH_TIMER_HZ
            deep_seconds = max(deep_seconds or 0.0, seconds)
        deep = "reached" if counts > 0 else "missed"
    elif (hardware := read_int(SUSPEND_STATS / "last_hw_sleep")) is not None:
        deep = "reached" if hardware > 0 else "missed"
        deep_seconds = hardware / 1_000_000
    fields["SLEEP_DEEP"] = deep
    if deep_seconds is not None:
        fields["SLEEP_DEEP_SECONDS"] = str(round(deep_seconds))

    for name, state in after.qcom.items():
        previous = before.qcom.get(name, state)
        prefix = f"SLEEP_QCOM_{field_name(name)}"
        fields[f"{prefix}_COUNT"] = str(state.count - previous.count)
        fields[f"{prefix}_SECONDS"] = str(
            round((state.accumulated - previous.accumulated) / ARCH_TIMER_HZ)
        )

    woken = sorted(
        (
            (count - before.wakeups.get(name, 0), name)
            for name, count in after.wakeups.items()
            if count > before.wakeups.get(name, 0)
        ),
        reverse=True,
    )
    if woken:
        fields["SLEEP_WAKEUP_SOURCES"] = ",".join(name for _, name in woken)
    if (irq := read_text(WAKEUP_IRQ)) is not None:
        fields["SLEEP_WAKEUP_IRQ"] = irq

    plugged = before.external_power or after.external_power
    fields["SLEEP_EXTERNAL_POWER"] = "yes" if plugged else "no"

    summary = [f"{action}: asleep {duration(slept)}", f"deep sleep {deep}"]
    for name in sorted(before.batteries.keys() & after.batteries.keys()):
        start, end = before.batteries[name], after.batteries[name]
        fields["SLEEP_BATTERY"] = name
        if start.capacity is None or end.capacity is None:
            break
        fields["SLEEP_BATTERY_BEFORE_PERCENT"] = str(start.capacity)
        fields["SLEEP_BATTERY_AFTER_PERCENT"] = str(end.capacity)
        battery = f"battery {start.capacity}% -> {end.capacity}%"
        if not plugged and slept >= MINIMUM_RATE_SECONDS:
            hours = slept / 3600
            rate = (start.capacity - end.capacity) / hours
            fields["SLEEP_BATTERY_PERCENT_PER_HOUR"] = f"{rate:.2f}"
            rates = [f"{rate:.2f} %/h"]
            start_energy, end_energy = start.energy_uwh(), end.energy_uwh()
            if start_energy is not None and end_energy is not None:
                milliwatts = (start_energy - end_energy) / hours / 1000
                fields["SLEEP_BATTERY_MILLIWATTS"] = f"{milliwatts:.0f}"
                rates.append(f"{milliwatts:.0f} mW")
            battery += f" ({', '.join(rates)})"
        summary.append(battery)
        break
    if plugged:
        summary.append("on external power")
    if result == "failed":
        summary.append(f"failed at {fields['SLEEP_FAILED_STEP'] or 'an unknown step'}")
    if woken:
        summary.append(f"woken by {fields['SLEEP_WAKEUP_SOURCES']}")

    warn = result == "failed" or (deep == "missed" and slept >= MINIMUM_RATE_SECONDS)
    fields["PRIORITY"] = str(PRIORITY_WARNING if warn else PRIORITY_INFO)
    fields["MESSAGE"] = ", ".join(summary)
    return fields


def journal(fields: dict[str, str]) -> None:
    payload = bytearray()
    for key, value in {"SYSLOG_IDENTIFIER": PROGRAM, **fields}.items():
        data = value.encode()
        if b"\n" in data:
            payload += (
                key.encode() + b"\n" + struct.pack("<Q", len(data)) + data + b"\n"
            )
        else:
            payload += key.encode() + b"=" + data + b"\n"
    with socket.socket(socket.AF_UNIX, socket.SOCK_DGRAM) as sock:
        sock.sendto(bytes(payload), JOURNAL_SOCKET)


def parse_args() -> argparse.Namespace:
    parser = argparse.ArgumentParser(
        prog=PROGRAM,
        description="Record each system sleep in the journal. systemd-sleep runs it "
        "before and after the sleep.",
    )
    parser.add_argument("phase", choices=("pre", "post"))
    parser.add_argument(
        "action", help="suspend, hibernate, hybrid-sleep or suspend-then-hibernate"
    )
    return parser.parse_args()


def main() -> int:
    arguments = parse_args()
    try:
        if arguments.phase == "pre":
            save(snapshot())
        else:
            journal(report(arguments.action, load(), snapshot()))
    except (SleepReportError, OSError) as e:
        print(f"{PROGRAM}: {e}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
