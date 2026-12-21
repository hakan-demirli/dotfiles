pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io

Singleton {
    id: root

    property string device: ""
    readonly property int maximum: readInteger(maximumFile)
    // The percent is -1 until the device gave its brightness.
    readonly property int percent: maximum > 0 && valueFile.loaded ? Math.round(readInteger(valueFile) * 100 / maximum) : -1

    signal applied

    function readInteger(file) {
        if (!file.loaded)
            return 0;
        const value = Number(file.text().trim());
        return Number.isFinite(value) ? value : 0;
    }

    function setPercent(value) {
        apply(`${value}%`);
    }

    function adjust(steps) {
        apply(`${Math.abs(steps) * 5}%${steps > 0 ? "+" : "-"}`);
    }

    function apply(value) {
        if (device.length > 0)
            control.exec(["brightnessctl", "--device", device, "set", value]);
    }

    function refresh() {
        valueFile.reload();
    }

    Process {
        command: ["brightnessctl", "--class", "backlight", "--machine-readable", "info"]
        running: true
        stdout: StdioCollector {
            onStreamFinished: root.device = text.trim().split(",")[0]
        }
    }

    Process {
        id: control

        onExited: root.applied()
    }

    Process {
        command: ["udevadm", "monitor", "--kernel", "--subsystem-match=backlight"]
        running: root.device.length > 0
        stdout: SplitParser {
            onRead: root.refresh()
        }
    }

    FileView {
        id: valueFile

        path: root.device.length > 0 ? `/sys/class/backlight/${root.device}/brightness` : ""
        preload: true
        printErrors: false
    }

    FileView {
        id: maximumFile

        path: root.device.length > 0 ? `/sys/class/backlight/${root.device}/max_brightness` : ""
        preload: true
        printErrors: false
    }
}
