pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io

// The questions of NetworkManager and BlueZ, which desktop-agent sends here.
Singleton {
    id: root

    property var prompts: []
    property var disks: []
    property string diskError: ""
    property string connecting: ""

    signal locked
    signal connectionFinished(string ssid, string error)

    function request(payload: var): void {
        if (!socket.connected)
            return;
        socket.write(`${JSON.stringify(payload)}\n`);
        socket.flush();
    }

    function answer(id: int, values: var): void {
        root.request({
            answer: id,
            values: values
        });
    }

    function cancel(id: int): void {
        root.request({
            cancel: id
        });
    }

    function connectNetwork(network: var): void {
        root.connecting = network.ssid;
        root.request({
            connect: network
        });
    }

    function openDisk(id: string): void {
        root.diskError = "";
        root.request({
            open_disk: id
        });
    }

    function ejectDisk(id: string): void {
        root.diskError = "";
        root.request({
            eject_disk: id
        });
    }

    function quitApp(app: var): void {
        root.request({
            quit_app: app
        });
    }

    function openTrayMenu(app: var, x: int, y: int): void {
        root.request({
            tray_menu: app,
            x: x,
            y: y
        });
    }

    function apply(line: string): void {
        let message = null;
        try {
            message = JSON.parse(line);
        } catch (error) {
            return;
        }
        if (Array.isArray(message.prompts))
            root.prompts = message.prompts;
        if (Array.isArray(message.disks))
            root.disks = message.disks;
        if (typeof message.disk_error === "string")
            root.diskError = message.disk_error;
        if (message.locked === true)
            root.locked();
        if (typeof message.connected === "string") {
            root.connecting = "";
            root.connectionFinished(message.connected, message.error);
        }
    }

    Socket {
        id: socket

        path: `${Quickshell.env("XDG_RUNTIME_DIR")}/desktop-agent.sock`
        connected: true

        parser: SplitParser {
            onRead: line => root.apply(line)
        }

        onConnectionStateChanged: {
            if (socket.connected)
                return;
            root.prompts = [];
            root.disks = [];
            root.connecting = "";
        }
    }

    Timer {
        interval: 2000
        repeat: true
        running: !socket.connected
        onTriggered: socket.connected = true
    }
}
