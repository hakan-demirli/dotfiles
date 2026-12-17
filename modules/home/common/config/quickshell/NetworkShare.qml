pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import Quickshell.Io
import Quickshell.Networking

ColumnLayout {
    id: root

    enum Status {
        Loading,
        Ready,
        PasswordUnavailable,
        EncodingFailed
    }

    required property WifiNetwork network

    readonly property int quietZone: 4

    property int status: NetworkShare.Status.Loading
    property string password: ""
    property var modules: []

    readonly property bool open: network ? NetworkService.isOpen(network) : false
    readonly property string profile: network && network.nmSettings.length > 0 ? network.nmSettings[0].uuid : ""

    readonly property string payload: {
        if (!network)
            return "";
        const ssid = escapeField(network.name);
        return open ? `WIFI:T:nopass;S:${ssid};;` : `WIFI:T:WPA;S:${ssid};P:${escapeField(password)};;`;
    }

    readonly property string statusText: {
        switch (status) {
        case NetworkShare.Status.Loading:
            return "Reading the password...";
        case NetworkShare.Status.PasswordUnavailable:
            return "Could not read the password";
        case NetworkShare.Status.EncodingFailed:
            return "Could not create the QR code";
        default:
            return "";
        }
    }

    spacing: Theme.space.medium

    function escapeField(value) {
        return value.replace(/([\\;,:"])/g, "\\$1");
    }

    function parseModules(text) {
        const matrix = text.split("\n").filter(line => line.length > 0).map(line => Array.from({
                length: line.length / 2
            }, (_, index) => line[index * 2] === "#"));
        return matrix.every(row => row.length === matrix.length) ? matrix : [];
    }

    function reveal(secret) {
        if (secret.length === 0) {
            status = NetworkShare.Status.PasswordUnavailable;
            return;
        }
        password = secret;
        encoder.running = true;
    }

    function draw(matrix) {
        modules = matrix;
        status = matrix.length > 0 ? NetworkShare.Status.Ready : NetworkShare.Status.EncodingFailed;
    }

    Component.onCompleted: {
        if (open)
            encoder.running = true;
        else if (profile.length > 0 && NetworkService.usesPassword(network))
            secretQuery.running = true;
        else
            status = NetworkShare.Status.PasswordUnavailable;
    }

    onModulesChanged: code.requestPaint()

    Process {
        id: secretQuery

        command: ["nmcli", "--escape", "no", "--show-secrets", "--get-values", "802-11-wireless-security.psk", "connection", "show", "uuid", root.profile]
        stdout: StdioCollector {
            id: secretOutput
        }
        onExited: exitCode => root.reveal(exitCode === 0 ? secretOutput.text.replace(/\n$/, "") : "")
        onRunningChanged: {
            if (!secretQuery.running && !encoder.running && root.status === NetworkShare.Status.Loading)
                root.status = NetworkShare.Status.PasswordUnavailable;
        }
    }

    Process {
        id: encoder

        command: ["qrencode", "--type", "ASCII", "--margin", "0"]
        stdinEnabled: true
        stdout: StdioCollector {
            id: encoderOutput
        }
        onStarted: {
            encoder.write(root.payload);
            encoder.stdinEnabled = false;
        }
        onExited: exitCode => root.draw(exitCode === 0 ? root.parseModules(encoderOutput.text) : [])
        onRunningChanged: {
            if (!encoder.running && root.status === NetworkShare.Status.Loading)
                root.status = NetworkShare.Status.EncodingFailed;
        }
    }

    Canvas {
        id: code

        Layout.fillWidth: true
        Layout.fillHeight: true
        visible: root.status === NetworkShare.Status.Ready
        onWidthChanged: code.requestPaint()
        onHeightChanged: code.requestPaint()
        onPaint: {
            const context = code.getContext("2d");
            context.reset();
            const count = root.modules.length;
            const span = count + root.quietZone * 2;
            const scale = Math.floor(Math.min(code.width, code.height) / span);
            if (count === 0 || scale < 1)
                return;
            const size = scale * span;
            const left = Math.floor((code.width - size) / 2);
            const top = Math.floor((code.height - size) / 2);
            context.fillStyle = ShellPalette.foreground;
            context.beginPath();
            context.roundedRect(left, top, size, size, Theme.shape.medium, Theme.shape.medium);
            context.fill();
            context.fillStyle = ShellPalette.background;
            root.modules.forEach((row, y) => row.forEach((dark, x) => {
                    if (dark)
                        context.fillRect(left + (x + root.quietZone) * scale, top + (y + root.quietZone) * scale, scale, scale);
                }));
        }
    }

    Text {
        Layout.fillWidth: true
        Layout.fillHeight: true
        visible: root.status !== NetworkShare.Status.Ready
        text: root.statusText
        color: ShellPalette.foregroundMuted
        horizontalAlignment: Text.AlignHCenter
        verticalAlignment: Text.AlignVCenter
        wrapMode: Text.Wrap
        font.family: Theme.font.plain
        font.pixelSize: Theme.font.bodyMediumSize
    }

    Text {
        Layout.fillWidth: true
        visible: root.open || root.password.length > 0
        text: root.open ? "No password needed" : "Password"
        color: ShellPalette.foregroundMuted
        horizontalAlignment: Text.AlignHCenter
        font.family: Theme.font.plain
        font.pixelSize: Theme.font.labelMediumSize
        font.weight: Theme.font.labelMediumWeight
    }

    TextEdit {
        Layout.fillWidth: true
        visible: root.password.length > 0
        text: root.password
        textFormat: TextEdit.PlainText
        readOnly: true
        selectByMouse: true
        wrapMode: TextEdit.WrapAnywhere
        horizontalAlignment: TextEdit.AlignHCenter
        color: ShellPalette.foreground
        selectionColor: ShellPalette.indicator
        selectedTextColor: ShellPalette.foreground
        font.family: Theme.font.mono
        font.pixelSize: Theme.font.titleMediumSize
    }
}
