pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import Quickshell.Networking

Item {
    id: root

    required property var network

    readonly property string name: network ? network.name : ""
    readonly property bool connected: network ? network.connected : false
    readonly property bool connecting: network ? network.state === ConnectionState.Connecting : false
    readonly property bool known: network ? network.known : false
    readonly property bool open: network ? NetworkService.isOpen(network) : false
    readonly property real signalLevel: network ? Math.max(0, Math.min(1, network.signalStrength)) : 0
    readonly property int bars: Math.max(1, Math.ceil(signalLevel * Theme.metrics.signalBarCount))
    readonly property bool passwordRequired: network ? NetworkService.requiresPassword(network) : false

    signal passwordRequested(var network)
    signal detailsRequested(var network)

    implicitHeight: Theme.metrics.controlRowHeight

    Rectangle {
        anchors.fill: parent
        radius: Theme.shape.large
        color: root.connected ? ShellPalette.indicator : area.pressed ? Qt.alpha(ShellPalette.foreground, Theme.state.pressedOpacity) : area.containsMouse ? Qt.alpha(ShellPalette.foreground, Theme.state.hoverOpacity) : "transparent"

        Behavior on color {
            ColorAnimation {
                duration: Theme.duration.short3
            }
        }
    }

    MouseArea {
        id: area

        anchors.fill: parent
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        onClicked: {
            if (root.connected)
                NetworkService.disconnectNetwork(root.network);
            else if (root.passwordRequired)
                root.passwordRequested(root.network);
            else
                NetworkService.connectNetwork(root.network, "");
        }
    }

    RowLayout {
        anchors.fill: parent
        anchors.leftMargin: Theme.space.medium
        anchors.rightMargin: Theme.space.medium
        spacing: Theme.space.medium

        Row {
            Layout.alignment: Qt.AlignVCenter
            spacing: Theme.metrics.listSpacing

            Repeater {
                model: Theme.metrics.signalBarCount

                Rectangle {
                    required property int index

                    width: Theme.metrics.signalBarWidth
                    height: Theme.metrics.signalBarBaseHeight + index * Theme.metrics.signalBarStep
                    y: Theme.icon.small - height
                    radius: Theme.metrics.stroke
                    color: index < root.bars ? ShellPalette.foreground : Qt.alpha(ShellPalette.foreground, Theme.opacity.inactive)
                }
            }
        }

        ColumnLayout {
            Layout.fillWidth: true
            spacing: 0

            Text {
                Layout.fillWidth: true
                text: root.name || "Hidden network"
                textFormat: Text.PlainText
                color: ShellPalette.foreground
                elide: Text.ElideRight
                font.family: Theme.font.plain
                font.pixelSize: Theme.font.bodyLargeSize
                font.weight: root.connected ? Theme.font.titleMediumWeight : Theme.font.bodyLargeWeight
            }

            Text {
                Layout.fillWidth: true
                text: {
                    if (root.connecting)
                        return "Connecting...";
                    if (root.connected)
                        return "Connected";
                    if (root.known)
                        return "Saved";
                    if (root.open)
                        return "Open";
                    return "Secured";
                }
                color: root.connected ? ShellPalette.foreground : ShellPalette.foregroundMuted
                elide: Text.ElideRight
                font.family: Theme.font.plain
                font.pixelSize: Theme.font.bodySmallSize
            }
        }

        Text {
            Layout.alignment: Qt.AlignVCenter
            text: root.connected ? "\ue5ca" : root.passwordRequired ? "\ue897" : "\ue5cc"
            color: root.connected ? ShellPalette.foreground : ShellPalette.foregroundMuted
            font.family: Theme.font.symbols
            font.pixelSize: Theme.icon.small
        }

        MenuIconButton {
            Layout.alignment: Qt.AlignVCenter
            icon: "\ue8b8"
            onActivated: root.detailsRequested(root.network)
        }
    }
}
