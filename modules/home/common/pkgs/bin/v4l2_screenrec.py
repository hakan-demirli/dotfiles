#!/usr/bin/env python3
import argparse
import json
import os
import re
import signal
import subprocess
import sys
from dataclasses import dataclass
from pathlib import Path

import gi

gi.require_version("Gst", "1.0")
from gi.repository import Gio, GLib, GLibUnix, Gst  # noqa: E402

PORTAL = "org.freedesktop.portal.Desktop"
PORTAL_PATH = "/org/freedesktop/portal/desktop"
SCREENCAST = "org.freedesktop.portal.ScreenCast"

SOURCE_MONITOR = 1
CURSOR_EMBEDDED = 2
PERSIST_UNTIL_REVOKED = 2

FRAMERATE = 60
VIDEO_BITRATE = 8_000_000
AUDIO_BITRATE = 128_000
FINISH_TIMEOUT_S = 10
REPEAT_FRAME_MS = 100
REQUEST_FRAME_MS = 200

# The GPU converts the colors, because this costs more CPU time than the encoder
# saves. The compositor sends upright frames with the transform of the output as
# a tag, which would make a player rotate them again.
PIPELINE = f"""
matroskamux name=mux ! filesink name=sink
pipewiresrc name=screen do-timestamp=true resend-last=true
  ! video/x-raw ! videorate ! video/x-raw,framerate={FRAMERATE}/1
  ! videocrop name=crop ! glupload ! glcolorconvert
  ! video/x-raw(memory:GLMemory),format=NV12,colorimetry=bt709
  ! gldownload ! video/x-raw,format=NV12 ! queue
  ! v4l2h264enc extra-controls="controls,video_bitrate={VIDEO_BITRATE}"
  ! video/x-h264,profile=high ! h264parse
  ! taginject tags="image-orientation=rotate-0" ! queue ! mux.
pulsesrc name=audio ! audioconvert ! audioresample ! audio/x-raw,channels=2
  ! opusenc bitrate={AUDIO_BITRATE} ! queue ! mux.
"""


class RecordingError(Exception):
    pass


@dataclass(frozen=True)
class Box:
    x: int
    y: int
    width: int
    height: int

    @classmethod
    def parse(cls, text: str) -> "Box":
        match = re.fullmatch(r"(-?\d+),(-?\d+) (\d+)x(\d+)", text)
        if match is None:
            raise argparse.ArgumentTypeError(
                f"not a geometry like '0,0 640x480': {text}"
            )
        return cls(*map(int, match.groups()))


@dataclass(frozen=True)
class Monitor:
    name: str
    focused: bool
    box: Box

    @classmethod
    def from_hyprland(cls, data: dict) -> "Monitor":
        width, height = data["width"], data["height"]
        if data["transform"] % 2:
            width, height = height, width
        scale = data["scale"]
        return cls(
            name=data["name"],
            focused=data["focused"],
            box=Box(data["x"], data["y"], round(width / scale), round(height / scale)),
        )

    def contains(self, box: Box) -> bool:
        return (
            self.box.x <= box.x < self.box.x + self.box.width
            and self.box.y <= box.y < self.box.y + self.box.height
        )


@dataclass(frozen=True)
class Crop:
    left: int
    top: int
    right: int
    bottom: int

    @classmethod
    def of(cls, region: Box, monitor: Monitor, frame: tuple[int, int]) -> "Crop":
        width, height = frame
        scale = width / monitor.box.width
        left = min(max(round((region.x - monitor.box.x) * scale), 0), width - 2)
        top = min(max(round((region.y - monitor.box.y) * scale), 0), height - 2)
        # The encoder takes only even sizes.
        crop_width = max(min(round(region.width * scale), width - left) // 2 * 2, 2)
        crop_height = max(min(round(region.height * scale), height - top) // 2 * 2, 2)
        return cls(left, top, width - left - crop_width, height - top - crop_height)


def select_monitor(output: str | None, region: Box | None) -> Monitor:
    reply = subprocess.run(
        ["hyprctl", "-j", "monitors"], check=True, capture_output=True
    )
    monitors = [Monitor.from_hyprland(data) for data in json.loads(reply.stdout)]
    for monitor in monitors:
        if region is not None:
            selected = monitor.contains(region)
        elif output is not None:
            selected = monitor.name == output
        else:
            selected = monitor.focused
        if selected:
            return monitor
    raise RecordingError("no output matches the selection")


class ScreenCast:
    """A portal session, which shares the screen while the process runs."""

    def __init__(self) -> None:
        self.bus = Gio.bus_get_sync(Gio.BusType.SESSION)
        self.requests = 0

    def _request(
        self, method: str, signature: str, *args, **options: GLib.Variant
    ) -> dict:
        self.requests += 1
        token = f"screenrec{os.getpid()}_{self.requests}"
        sender = self.bus.get_unique_name()[1:].replace(".", "_")
        loop = GLib.MainLoop()
        replies = []

        def on_response(_bus, _sender, _path, _interface, _signal, parameters):
            replies.append(parameters.unpack())
            loop.quit()

        subscription = self.bus.signal_subscribe(
            PORTAL,
            "org.freedesktop.portal.Request",
            "Response",
            f"{PORTAL_PATH}/request/{sender}/{token}",
            None,
            Gio.DBusSignalFlags.NONE,
            on_response,
        )
        options["handle_token"] = GLib.Variant("s", token)
        self._call(method, GLib.Variant(signature, (*args, options)))
        loop.run()
        self.bus.signal_unsubscribe(subscription)

        status, results = replies[0]
        if status != 0:
            raise RecordingError(
                f"the portal did not grant {method} (response {status})"
            )
        return results

    def _call(self, method: str, parameters: GLib.Variant) -> None:
        self.bus.call_sync(
            PORTAL,
            PORTAL_PATH,
            SCREENCAST,
            method,
            parameters,
            None,
            Gio.DBusCallFlags.NONE,
            -1,
            None,
        )

    def share(
        self, monitor: Monitor, token_file: Path
    ) -> tuple[int, int, tuple[int, int]]:
        session = self._request(
            "CreateSession",
            "(a{sv})",
            session_handle_token=GLib.Variant("s", f"screenrec{os.getpid()}"),
        )["session_handle"]

        options = {
            "types": GLib.Variant("u", SOURCE_MONITOR),
            "cursor_mode": GLib.Variant("u", CURSOR_EMBEDDED),
            "persist_mode": GLib.Variant("u", PERSIST_UNTIL_REVOKED),
        }
        if token_file.exists():
            options["restore_token"] = GLib.Variant("s", token_file.read_text())
        self._request("SelectSources", "(oa{sv})", session, **options)
        results = self._request("Start", "(osa{sv})", session, "")

        node, properties = results["streams"][0]
        if properties.get("mapping_id", monitor.name) != monitor.name:
            raise RecordingError(
                f"the portal shares another output than {monitor.name}"
            )

        # A token is valid for one session, which returns the next one.
        token_file.unlink(missing_ok=True)
        if "restore_token" in results:
            token_file.parent.mkdir(parents=True, exist_ok=True)
            token_file.write_text(results["restore_token"])

        reply, descriptors = self.bus.call_with_unix_fd_list_sync(
            PORTAL,
            PORTAL_PATH,
            SCREENCAST,
            "OpenPipeWireRemote",
            GLib.Variant("(oa{sv})", (session, {})),
            GLib.VariantType("(h)"),
            Gio.DBusCallFlags.NONE,
            -1,
            None,
            None,
        )
        return descriptors.get(reply.unpack()[0]), node, properties["size"]


def record(pipeline: Gst.Pipeline, monitor: Monitor) -> None:
    loop = GLib.MainLoop()
    errors = []
    screen = pipeline.get_by_name("screen")

    # The compositor sends no frames while the screen does not change, so the last
    # one is repeated. Before the first frame, pipewiresrc has nothing to repeat
    # and waits for it in a busy loop, which keeps the frame from arriving.
    def repeat_frames(_pad, _info) -> Gst.PadProbeReturn:
        screen.set_property("keepalive-time", REPEAT_FRAME_MS)
        return Gst.PadProbeReturn.REMOVE

    def has_frame() -> bool:
        return screen.get_property("keepalive-time") > 0

    # A screenshot makes the compositor paint a screen that does not change.
    def request_frame() -> bool:
        nonlocal screenshot
        if has_frame():
            return GLib.SOURCE_REMOVE
        if screenshot is None or screenshot.poll() is not None:
            screenshot = subprocess.Popen(
                ["grim", "-t", "ppm", "-o", monitor.name, "/dev/null"]
            )
        return GLib.SOURCE_CONTINUE

    screenshot = None
    screen.get_static_pad("src").add_probe(Gst.PadProbeType.BUFFER, repeat_frames)
    GLib.timeout_add(REQUEST_FRAME_MS, request_frame)

    def fail(message: str) -> bool:
        errors.append(message)
        loop.quit()
        return GLib.SOURCE_REMOVE

    def finish() -> bool:
        if not has_frame():
            return fail("the screen sent no frame")
        pipeline.send_event(Gst.Event.new_eos())
        GLib.timeout_add_seconds(
            FINISH_TIMEOUT_S, fail, "the recording did not finish in time"
        )
        return GLib.SOURCE_REMOVE

    def on_message(_bus, message: Gst.Message) -> None:
        if message.type == Gst.MessageType.EOS:
            loop.quit()
        elif message.type == Gst.MessageType.ERROR:
            error, details = message.parse_error()
            fail(f"{error.message} ({details})")

    bus = pipeline.get_bus()
    bus.add_signal_watch()
    bus.connect("message", on_message)
    for stop_signal in (signal.SIGINT, signal.SIGTERM):
        GLibUnix.signal_add(GLib.PRIORITY_HIGH, stop_signal, finish)

    pipeline.set_state(Gst.State.PLAYING)
    loop.run()
    pipeline.set_state(Gst.State.NULL)
    if errors:
        raise RecordingError(errors[0])


def main() -> None:
    parser = argparse.ArgumentParser(
        description="Record the screen with the GPU and a V4L2 encoder."
    )
    parser.add_argument("--file", required=True)
    parser.add_argument("--audio-device")
    area = parser.add_mutually_exclusive_group()
    area.add_argument("--output")
    area.add_argument("--geometry", type=Box.parse)
    args = parser.parse_args()

    Gst.init(None)
    state_home = Path(os.environ.get("XDG_STATE_HOME", Path.home() / ".local/state"))
    monitor = select_monitor(args.output, args.geometry)
    screencast = ScreenCast()
    descriptor, node, frame = screencast.share(
        monitor, state_home / "screen-record" / f"restore-token-{monitor.name}"
    )

    pipeline = Gst.parse_launch(PIPELINE)
    pipeline.get_by_name("sink").set_property("location", args.file)
    screen = pipeline.get_by_name("screen")
    screen.set_property("fd", descriptor)
    screen.set_property("path", str(node))
    if args.audio_device:
        pipeline.get_by_name("audio").set_property("device", args.audio_device)
    if args.geometry is not None:
        crop = Crop.of(args.geometry, monitor, frame)
        for side in ("left", "top", "right", "bottom"):
            pipeline.get_by_name("crop").set_property(side, getattr(crop, side))
    record(pipeline, monitor)


if __name__ == "__main__":
    try:
        main()
    except (RecordingError, GLib.Error) as error:
        sys.exit(f"v4l2-screenrec: {error}")
