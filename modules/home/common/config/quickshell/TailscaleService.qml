pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io

Singleton {
    id: root

    property bool installed: false
    property string backendState: ""
    property var exitNodes: []
    property bool lanAccess: false
    property string operator: ""
    property string lastError: ""

    readonly property bool running: root.backendState === "Running"
    readonly property var exitNode: root.exitNodes.find(node => node.selected) ?? null
    readonly property bool exitNodeOffline: root.exitNode !== null && !root.exitNode.online
    readonly property bool busy: change.running
    // Tailscale takes changes only from the user that it has as its operator.
    readonly property bool selectable: root.running && root.exitNodes.length > 0 && root.operator === Quickshell.env("USER")

    readonly property string status: {
        if (!root.running)
            return "Not connected";
        if (root.exitNodeOffline)
            return `${root.exitNode.name} is offline`;
        return root.exitNode ? `Via ${root.exitNode.name}` : "Direct";
    }

    function applyStatus(text: string): void {
        let status = null;
        try {
            status = JSON.parse(text);
        } catch (error) {
            return;
        }
        root.installed = true;
        root.backendState = status.BackendState ?? "";
        root.exitNodes = Object.values(status.Peer ?? {}).filter(peer => peer.ExitNodeOption || peer.ExitNode).map(peer => ({
                    id: peer.ID,
                    address: peer.TailscaleIPs[0],
                    name: peer.DNSName.split(".")[0] || peer.HostName,
                    online: peer.Online,
                    selected: peer.ExitNode
                })).sort((a, b) => a.name.localeCompare(b.name));
    }

    function applyPrefs(prefs: var): void {
        root.lanAccess = prefs.ExitNodeAllowLANAccess === true;
        root.operator = prefs.OperatorUser ?? "";
    }

    function refresh(): void {
        if (statusQuery.running)
            settle.restart();
        else
            statusQuery.running = true;
    }

    function selectExitNode(address: string): void {
        root.set([`--exit-node=${address}`]);
    }

    function setLanAccess(allowed: bool): void {
        root.set([`--exit-node-allow-lan-access=${allowed}`]);
    }

    function set(args: var): void {
        if (change.running)
            return;
        root.lastError = "";
        change.command = ["tailscale", "set", ...args];
        change.running = true;
    }

    Process {
        id: statusQuery

        command: ["tailscale", "status", "--json"]
        stdout: StdioCollector {
            onStreamFinished: root.applyStatus(text)
        }
    }

    Process {
        id: change

        stderr: StdioCollector {
            id: changeError
        }
        onExited: code => {
            if (code !== 0)
                root.lastError = changeError.text.trim().split("\n")[0] || "Tailscale did not accept the change";
            root.refresh();
        }
    }

    // tailscaled reports each change on this bus, so nothing here polls.
    Process {
        id: watcher

        command: ["tailscale", "debug", "watch-ipn", "--initial"]
        running: true
        stdout: SplitParser {
            // The output is a series of indented objects, and the preferences
            // are the part that the status does not have.
            splitMarker: "\n}\n"
            onRead: data => {
                const start = data.indexOf("{");
                if (start < 0)
                    return;
                try {
                    const event = JSON.parse(`${data.slice(start)}\n}`);
                    if (event.Prefs)
                        root.applyPrefs(event.Prefs);
                } catch (error) {
                    console.warn(`tailscale: ${error}`);
                }
                settle.restart();
            }
        }
        onExited: retry.start()
    }

    Timer {
        id: settle

        interval: 300
        onTriggered: root.refresh()
    }

    // tailscaled restarts on an update.
    Timer {
        id: retry

        interval: 5000
        onTriggered: {
            if (!root.installed)
                return;
            root.backendState = "";
            watcher.running = true;
        }
    }
}
