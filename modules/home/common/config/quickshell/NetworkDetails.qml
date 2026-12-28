pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import Quickshell.Io
import Quickshell.Networking

ColumnLayout {
    id: root

    required property WifiNetwork network

    property var accessPoints: []
    property var addressing: null

    readonly property string interfaceName: network ? network.device.name : ""
    readonly property bool connected: network ? network.connected : false
    readonly property var accessPoint: accessPoints.find(point => point.inUse) || accessPoints[0] || null
    readonly property var bands: [...new Set(accessPoints.map(point => point.band))].filter(band => band !== NetworkService.Band.Unknown).sort((a, b) => a - b)

    readonly property var details: {
        if (!network)
            return [];
        const rows = [
            {
                label: "Signal",
                value: `${Math.round(Math.max(0, Math.min(1, network.signalStrength)) * 100)}%`
            },
            {
                label: "Security",
                value: NetworkService.securityName(network.security)
            }
        ];
        if (accessPoint) {
            rows.push({
                label: "Channel",
                value: [`${accessPoint.channel} (${NetworkService.bandName(accessPoint.band)})`, ...bands.filter(band => band !== accessPoint.band).map(band => `also ${NetworkService.bandName(band)}`)].join(", ")
            });
            if (accessPoint.rate > 0)
                rows.push({
                    label: "Max rate",
                    value: `${accessPoint.rate} Mbit/s`
                });
            rows.push({
                label: "BSSID",
                value: accessPoint.bssid
            });
        }
        if (connected && addressing) {
            if (addressing.address.length > 0)
                rows.push({
                    label: "IP address",
                    value: addressing.address
                });
            if (addressing.gateway.length > 0)
                rows.push({
                    label: "Gateway",
                    value: addressing.gateway
                });
            if (addressing.dns.length > 0)
                rows.push({
                    label: "DNS",
                    value: addressing.dns.join(", ")
                });
        }
        return rows;
    }

    signal shareRequested
    signal forgetRequested

    spacing: Theme.space.small

    function fields(line) {
        const result = [""];
        for (let index = 0; index < line.length; index++) {
            const character = line[index];
            if (character === "\\" && index + 1 < line.length)
                result[result.length - 1] += line[++index];
            else if (character === ":")
                result.push("");
            else
                result[result.length - 1] += character;
        }
        return result;
    }

    function parseAccessPoints(text) {
        const ssid = network ? network.name : "";
        const points = [];
        if (ssid.length === 0)
            return points;
        for (const line of text.split("\n")) {
            const values = fields(line);
            if (values.length !== 7 || values[2] !== ssid)
                continue;
            const channel = parseInt(values[3]);
            const frequency = parseInt(values[4]);
            const rate = parseInt(values[5]);
            const signal = parseInt(values[6]);
            if ([channel, frequency, rate, signal].some(Number.isNaN))
                continue;
            points.push({
                inUse: values[0] === "*",
                bssid: values[1],
                channel: channel,
                frequency: frequency,
                band: NetworkService.bandOf(frequency),
                rate: rate,
                signal: signal
            });
        }
        return points.sort((a, b) => b.signal - a.signal);
    }

    function parseAddressing(text) {
        const result = {
            address: "",
            gateway: "",
            dns: []
        };
        for (const line of text.split("\n")) {
            const values = fields(line);
            if (values.length !== 2 || values[1].length === 0)
                continue;
            switch (values[0].replace(/\[\d+\]$/, "")) {
            case "IP4.ADDRESS":
                if (result.address.length === 0)
                    result.address = values[1];
                break;
            case "IP4.GATEWAY":
                result.gateway = values[1];
                break;
            case "IP4.DNS":
                result.dns.push(values[1]);
                break;
            }
        }
        return result;
    }

    function refresh() {
        if (interfaceName.length === 0)
            return;
        accessPointQuery.running = true;
        if (connected)
            addressQuery.running = true;
    }

    Component.onCompleted: refresh()

    Connections {
        target: root.network

        function onSignalStrengthChanged() {
            root.refresh();
        }

        function onConnectedChanged() {
            root.refresh();
        }
    }

    Process {
        id: accessPointQuery

        command: ["nmcli", "--terse", "--fields", "IN-USE,BSSID,SSID,CHAN,FREQ,RATE,SIGNAL", "device", "wifi", "list", "ifname", root.interfaceName, "--rescan", "no"]
        stdout: StdioCollector {
            onStreamFinished: root.accessPoints = root.parseAccessPoints(text)
        }
    }

    Process {
        id: addressQuery

        command: ["nmcli", "--terse", "--fields", "IP4.ADDRESS,IP4.GATEWAY,IP4.DNS", "device", "show", root.interfaceName]
        stdout: StdioCollector {
            onStreamFinished: root.addressing = root.parseAddressing(text)
        }
    }

    // Both buttons are as wide as the longer one.
    TextMetrics {
        id: widestLabel

        text: "Ping internet"
        font.family: Theme.font.plain
        font.pixelSize: Theme.font.labelMediumSize
        font.weight: Theme.font.labelMediumWeight
    }

    Rectangle {
        Layout.fillWidth: true
        Layout.fillHeight: true
        Layout.maximumHeight: implicitHeight
        implicitHeight: (root.details.length + (root.connected ? 2 : 0)) * Theme.metrics.compactButtonHeight + Theme.space.small * 2
        radius: Theme.shape.large
        color: ShellPalette.surface
        border.width: Theme.metrics.stroke
        border.color: ShellPalette.indicator

        MenuList {
            anchors.fill: parent
            anchors.margins: Theme.space.extraSmall
            spacing: 0

            Repeater {
                model: root.details

                RowLayout {
                    id: detail

                    required property var modelData

                    width: parent?.width ?? 0
                    height: Theme.metrics.compactButtonHeight
                    spacing: Theme.space.medium

                    Text {
                        Layout.leftMargin: Theme.space.small
                        text: detail.modelData.label
                        color: ShellPalette.foregroundMuted
                        font.family: Theme.font.plain
                        font.pixelSize: Theme.font.bodyMediumSize
                    }

                    Text {
                        Layout.fillWidth: true
                        Layout.rightMargin: Theme.space.small
                        text: detail.modelData.value
                        textFormat: Text.PlainText
                        color: ShellPalette.foreground
                        horizontalAlignment: Text.AlignRight
                        elide: Text.ElideRight
                        font.family: Theme.font.mono
                        font.pixelSize: Theme.font.bodyMediumSize
                    }
                }
            }

            PingRow {
                visible: root.connected
                width: parent?.width ?? 0
                label: "Ping router"
                buttonWidth: widestLabel.advanceWidth + Theme.space.medium * 2
                host: root.addressing?.gateway ?? ""
                device: root.interfaceName
            }

            PingRow {
                visible: root.connected
                width: parent?.width ?? 0
                label: "Ping internet"
                buttonWidth: widestLabel.advanceWidth + Theme.space.medium * 2
                host: "1.1.1.1"
            }
        }
    }

    Item {
        Layout.fillHeight: true
    }

    RowLayout {
        Layout.fillWidth: true
        spacing: Theme.space.small

        ChoiceButton {
            Layout.fillWidth: true
            visible: root.network?.known ?? false
            implicitHeight: Theme.metrics.primaryButtonHeight
            text: "Forget"
            onActivated: root.forgetRequested()
        }

        Rectangle {
            Layout.fillWidth: true
            visible: root.network !== null && NetworkService.shareable(root.network)
            implicitHeight: Theme.metrics.primaryButtonHeight
            radius: Theme.shape.full
            color: ShellPalette.foreground

            Text {
                anchors.centerIn: parent
                text: "Share"
                color: ShellPalette.background
                font.family: Theme.font.plain
                font.pixelSize: Theme.font.labelLargeSize
                font.weight: Theme.font.labelLargeWeight
            }

            ActionArea {
                cornerRadius: parent.radius
                onActivated: root.shareRequested()
            }
        }
    }
}
