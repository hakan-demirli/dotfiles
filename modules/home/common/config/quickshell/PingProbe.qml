import QtQuick
import Quickshell.Io

// Pings a host some times when it is told to, and gives the time and the loss.
Item {
    id: root

    property string host: ""
    // The pings leave from this device, also when an exit node takes the rest.
    property string device: ""

    readonly property int count: 10
    readonly property alias running: process.running
    // The pings by their number. A lost one has no time.
    property var pings: []

    readonly property var times: root.pings.map(ping => ping.time).filter(time => time !== null)
    readonly property bool measured: root.pings.length > 0
    readonly property real latency: root.times.length === 0 ? -1 : root.times.reduce((sum, time) => sum + time, 0) / root.times.length
    readonly property int loss: root.measured ? Math.round(root.pings.filter(ping => ping.time === null).length * 100 / root.pings.length) : 0

    // Each answer as it comes, and the average of all of them at the end.
    readonly property string result: {
        if (!root.measured)
            return "";
        if (root.running) {
            const last = root.pings[root.pings.length - 1].time;
            return last === null ? "..." : `${Math.round(last)} ms`;
        }
        if (root.latency < 0)
            return "No answer";
        return root.loss > 0 ? `${Math.round(root.latency)} ms, ${root.loss}% lost` : `${Math.round(root.latency)} ms`;
    }

    function start(): void {
        if (root.host.length === 0 || process.running)
            return;
        root.pings = [];
        process.running = true;
    }

    function record(line: string): void {
        const number = /icmp_seq=(\d+)/.exec(line);
        if (!number)
            return;
        const time = /time=([\d.]+) ms/.exec(line);
        const ping = {
            number: Number(number[1]),
            time: time ? Number(time[1]) : null
        };
        root.pings = [...root.pings.filter(other => other.number !== ping.number), ping];
    }

    width: 0
    height: 0
    visible: false

    onHostChanged: root.pings = []

    Process {
        id: process

        command: ["env", "LC_ALL=C", "ping", "-n", "-O", "-W", "1", "-i", "0.2", "-c", String(root.count), ...(root.device.length > 0 ? ["-I", root.device] : []), root.host]
        stdout: SplitParser {
            onRead: line => root.record(line)
        }
    }
}
