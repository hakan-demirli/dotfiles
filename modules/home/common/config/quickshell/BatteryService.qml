pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io

Singleton {
    id: root

    property string device: ""
    readonly property var supply: ueventFile.loaded ? parseUevent(ueventFile.text()) : ({})

    readonly property bool available: "CAPACITY" in supply
    readonly property int percentage: available ? readInteger("CAPACITY") : -1
    readonly property string status: supply.STATUS || "Unavailable"
    readonly property bool charging: status === "Charging" || status === "Full"

    readonly property string quantity: "ENERGY_NOW" in supply ? "ENERGY" : "CHARGE"
    readonly property int rate: Math.abs(readInteger(quantity === "ENERGY" ? "POWER_NOW" : "CURRENT_NOW"))
    // The power that the device takes from its battery. A charging battery
    // does not tell what the device takes, so the power is 0 then.
    readonly property real watts: status !== "Discharging" ? 0 : quantity === "ENERGY" ? rate / 1e6 : rate * readInteger("VOLTAGE_NOW") / 1e12
    readonly property int amount: readInteger(`${quantity}_NOW`)
    readonly property int amountFull: readInteger(`${quantity}_FULL`)
    readonly property int amountFullDesign: readInteger(`${quantity}_FULL_DESIGN`)
    readonly property int health: amountFull > 0 && amountFullDesign > 0 ? Math.round(amountFull * 100 / amountFullDesign) : -1
    readonly property int chargeLimit: "CHARGE_CONTROL_END_THRESHOLD" in supply ? readInteger("CHARGE_CONTROL_END_THRESHOLD") : -1

    readonly property int remainingMinutes: rate > 0 && (status === "Charging" || status === "Discharging") ? Math.round((status === "Charging" ? Math.max(0, amountFull - amount) : amount) * 60 / rate) : -1
    readonly property string remainingTime: remainingMinutes >= 0 ? formatDuration(remainingMinutes) : ""
    readonly property string detail: remainingTime.length > 0 ? remainingTime : status

    function parseUevent(text) {
        const prefix = "POWER_SUPPLY_";
        const fields = {};
        for (const line of text.split("\n")) {
            const separator = line.indexOf("=");
            if (line.startsWith(prefix) && separator > prefix.length)
                fields[line.slice(prefix.length, separator)] = line.slice(separator + 1).trim();
        }
        return fields;
    }

    function pickBattery(text) {
        const names = text.trim().split("\n").map(line => line.split("/")[0]).filter(name => name.length > 0 && !name.startsWith("hid-"));
        names.sort();
        return names[0] || "";
    }

    function refresh() {
        ueventFile.reload();
    }

    function readInteger(key) {
        const value = Number(supply[key]);
        return Number.isFinite(value) ? value : 0;
    }

    function formatDuration(totalMinutes) {
        const hours = Math.floor(totalMinutes / 60);
        const minutes = totalMinutes % 60;
        return hours > 0 ? `${hours}h${minutes}m` : `${minutes}m`;
    }

    Process {
        command: ["sh", "-c", "cd /sys/class/power_supply && grep -lx Battery -- */type"]
        running: true
        stdout: StdioCollector {
            onStreamFinished: root.device = root.pickBattery(text)
        }
    }

    FileView {
        id: ueventFile

        path: root.device.length > 0 ? `/sys/class/power_supply/${root.device}/uevent` : ""
        preload: true
        printErrors: false
    }

    Timer {
        interval: 5000
        repeat: true
        running: root.device.length > 0
        onTriggered: ueventFile.reload()
    }
}
