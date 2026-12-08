#!/usr/bin/env python3
from __future__ import annotations

import argparse
import json
import os
import sys
import tempfile
import time
import urllib.error
import urllib.request
from dataclasses import dataclass
from datetime import date, datetime, timedelta
from pathlib import Path

import icalendar
import recurring_ical_events

FETCH_TIMEOUT = 15
DEFAULT_DAYS = 180
DEFAULT_MAX_AGE = 300
MILLISECONDS = 1000


def xdg_path(variable: str, fallback: str, *parts: str) -> Path:
    base = os.environ.get(variable) or str(Path.home() / fallback)
    return Path(base).joinpath(*parts)


URL_FILE = xdg_path("XDG_CONFIG_HOME", ".config", "secrets", "calendar", "deadlines")
CACHE_FILE = xdg_path("XDG_CACHE_HOME", ".cache", "deadlines", "calendar.ics")


class FeedError(RuntimeError):
    pass


@dataclass(frozen=True)
class Feed:
    text: str | None
    updated: int | None
    error: str


@dataclass(frozen=True)
class Deadline:
    title: str
    start: int
    end: int
    all_day: bool

    def as_json(self) -> dict[str, object]:
        return {
            "title": self.title,
            "start": self.start,
            "end": self.end,
            "allDay": self.all_day,
        }


def read_url(path: Path) -> str:
    try:
        url = path.read_text(encoding="utf-8").strip()
    except FileNotFoundError as error:
        raise FeedError(f"no calendar address in {path}") from error
    except OSError as error:
        raise FeedError(f"cannot read {path}: {error.strerror}") from error
    if not url.startswith("https://"):
        raise FeedError(f"{path} does not contain an https address")
    return url


def fetch(url: str) -> str:
    request = urllib.request.Request(url, headers={"User-Agent": "deadlines"})
    try:
        with urllib.request.urlopen(request, timeout=FETCH_TIMEOUT) as response:
            return response.read().decode("utf-8")
    except urllib.error.HTTPError as error:
        raise FeedError(f"calendar server answered {error.code}") from error
    except (urllib.error.URLError, TimeoutError) as error:
        raise FeedError("calendar is not reachable") from error
    except UnicodeDecodeError as error:
        raise FeedError("calendar is not UTF-8") from error


def write_cache(path: Path, text: str) -> None:
    path.parent.mkdir(parents=True, exist_ok=True, mode=0o700)
    descriptor, temporary = tempfile.mkstemp(dir=path.parent, prefix=".calendar-")
    try:
        with os.fdopen(descriptor, "w", encoding="utf-8") as cache:
            cache.write(text)
        os.replace(temporary, path)
    except BaseException:
        Path(temporary).unlink(missing_ok=True)
        raise


def read_cache(path: Path) -> Feed | None:
    try:
        text = path.read_text(encoding="utf-8")
        updated = int(path.stat().st_mtime * MILLISECONDS)
    except (OSError, UnicodeError):
        return None
    return Feed(text, updated, "")


def load_feed(url_file: Path, cache_file: Path, max_age: int) -> Feed:
    cached = read_cache(cache_file)
    now = int(time.time() * MILLISECONDS)
    if (
        cached is not None
        and cached.updated is not None
        and now - cached.updated < max_age * MILLISECONDS
    ):
        return cached
    try:
        text = fetch(read_url(url_file))
    except FeedError as error:
        if cached is None:
            return Feed(None, None, str(error))
        return Feed(cached.text, cached.updated, str(error))
    try:
        write_cache(cache_file, text)
    except OSError as error:
        print(f"deadlines: cannot write {cache_file}: {error}", file=sys.stderr)
    return Feed(text, now, "")


def epoch_milliseconds(value: date | datetime) -> int:
    if not isinstance(value, datetime):
        value = datetime(value.year, value.month, value.day)
    if value.tzinfo is None:
        value = value.astimezone()
    return int(value.timestamp() * MILLISECONDS)


def event_end(component: icalendar.Event, start: date | datetime) -> date | datetime:
    if "DTEND" in component:
        return component.decoded("DTEND")
    if "DURATION" in component:
        return start + component.decoded("DURATION")
    return start if isinstance(start, datetime) else start + timedelta(days=1)


def deadlines(text: str, start: datetime, end: datetime) -> list[Deadline]:
    calendar = icalendar.Calendar.from_ical(text)
    found = []
    for component in recurring_ical_events.of(calendar).between(start, end):
        first = component.decoded("DTSTART")
        last = event_end(component, first)
        title = str(component.get("SUMMARY", "")).strip() or "Untitled"
        found.append(
            Deadline(
                title=title,
                start=epoch_milliseconds(first),
                end=epoch_milliseconds(last),
                all_day=not isinstance(first, datetime),
            )
        )
    return sorted(found, key=lambda deadline: (deadline.start, deadline.title))


def collect(args: argparse.Namespace) -> tuple[Feed, list[Deadline], str]:
    feed = load_feed(args.url_file, args.cache_file, args.max_age)
    if feed.text is None:
        return feed, [], feed.error
    now = datetime.now().astimezone()
    try:
        found = deadlines(feed.text, now, now + timedelta(days=args.days))
    except ValueError as error:
        return feed, [], f"calendar cannot be parsed: {error}"
    return feed, found, feed.error


def remaining(milliseconds: int) -> str:
    minutes = max(0, milliseconds // (60 * MILLISECONDS))
    days, minutes = divmod(minutes, 24 * 60)
    hours, minutes = divmod(minutes, 60)
    if days:
        return f"{days}d {hours}h"
    if hours:
        return f"{hours}h {minutes}m"
    return f"{minutes}m"


def describe(deadline: Deadline) -> str:
    first = datetime.fromtimestamp(deadline.start / MILLISECONDS).astimezone()
    if not deadline.all_day:
        return first.strftime("%a %d %b %H:%M")
    last = datetime.fromtimestamp(deadline.end / MILLISECONDS).astimezone()
    last -= timedelta(days=1)
    if last.date() <= first.date():
        return first.strftime("%a %d %b")
    return f"{first.strftime('%a %d %b')} - {last.strftime('%a %d %b')}"


def print_json(args: argparse.Namespace) -> int:
    feed, found, error = collect(args)
    print(
        json.dumps(
            {
                "updated": feed.updated,
                "error": error,
                "events": [deadline.as_json() for deadline in found],
            }
        )
    )
    return 0


def print_list(args: argparse.Namespace) -> int:
    _, found, error = collect(args)
    if error:
        print(f"deadlines: {error}", file=sys.stderr)
    now = int(time.time() * MILLISECONDS)
    for deadline in found:
        left = (
            "now" if deadline.start <= now else f"in {remaining(deadline.start - now)}"
        )
        print(f"{left:<12} {describe(deadline):<28} {deadline.title}")
    return 1 if error and not found else 0


def non_negative(value: str) -> int:
    try:
        number = int(value)
    except ValueError as error:
        raise argparse.ArgumentTypeError("must be an integer") from error
    if number < 0:
        raise argparse.ArgumentTypeError("must not be negative")
    return number


def main() -> int:
    parser = argparse.ArgumentParser(
        description="Upcoming events of the deadlines calendar"
    )
    parser.add_argument(
        "--days", type=non_negative, default=DEFAULT_DAYS, help="days to look ahead"
    )
    parser.add_argument(
        "--max-age",
        type=non_negative,
        default=DEFAULT_MAX_AGE,
        help="seconds before the cached calendar is fetched again",
    )
    parser.add_argument(
        "--url-file", type=Path, default=URL_FILE, help="file with the iCal address"
    )
    parser.add_argument(
        "--cache-file", type=Path, default=CACHE_FILE, help="cached calendar copy"
    )
    parser.add_argument(
        "command",
        nargs="?",
        default="list",
        choices=("list", "json"),
        help="print a list (default) or JSON for Quickshell",
    )
    args = parser.parse_args()
    return print_json(args) if args.command == "json" else print_list(args)


if __name__ == "__main__":
    raise SystemExit(main())
