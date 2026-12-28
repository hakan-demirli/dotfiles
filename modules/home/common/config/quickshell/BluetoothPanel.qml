pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Bluetooth

Item {
    id: root

    readonly property var adapter: Bluetooth.defaultAdapter
    readonly property var devices: {
        if (!adapter)
            return [];
        const result = [];
        for (const device of adapter.devices.values)
            result.push(device);
        result.sort((a, b) => {
            if (a.connected !== b.connected)
                return a.connected ? -1 : 1;
            if (a.paired !== b.paired)
                return a.paired ? -1 : 1;
            return (a.name || a.deviceName).localeCompare(b.name || b.deviceName);
        });
        return result;
    }

    // The device that the user is asked about before it goes away.
    property BluetoothDevice leaving: null

    signal requestClose

    implicitWidth: Theme.metrics.menuWidth
    implicitHeight: Theme.metrics.panelTallHeight
    focus: true

    Keys.onEscapePressed: {
        if (root.leaving)
            root.leaving = null;
        else
            MenuTrail.back();
    }

    function updateDiscovery() {
        if (adapter)
            adapter.discovering = adapter.enabled;
    }

    function rescan() {
        if (!adapter || !adapter.enabled)
            return;
        if (adapter.discovering)
            adapter.discovering = false;
        discoveryRestart.restart();
    }

    function label(device: BluetoothDevice): string {
        return device.name || device.deviceName || "Unknown device";
    }

    // The user selected this device, so it may connect again on its own.
    function pair(device) {
        device.trusted = true;
        device.pair();
    }

    Component.onCompleted: updateDiscovery()
    Component.onDestruction: {
        if (adapter)
            adapter.discovering = false;
    }
    onAdapterChanged: updateDiscovery()

    ScriptModel {
        id: deviceModel

        values: root.devices
    }

    Timer {
        id: discoveryRestart

        interval: 200
        onTriggered: {
            if (root.adapter && root.adapter.enabled)
                root.adapter.discovering = true;
        }
    }

    ColumnLayout {
        anchors.fill: parent
        anchors.margins: Theme.space.large
        spacing: Theme.space.small

        MenuHeader {
            Layout.fillWidth: true
            title: root.leaving ? root.label(root.leaving) : "Bluetooth"
            showBack: root.leaving !== null
            onBack: root.leaving = null
            subtitle: root.adapter ? root.adapter.enabled ? "Nearby devices" : "Bluetooth is off" : "No adapter"
            onClose: root.requestClose()
        }

        ConfirmAction {
            Layout.fillWidth: true
            Layout.fillHeight: true
            visible: root.leaving !== null
            icon: "\ue872"
            title: "Forget"
            prompt: "Remove this device? It must pair again to connect."
            onCancelled: root.leaving = null
            onConfirmed: {
                root.leaving.forget();
                root.leaving = null;
            }
        }

        Rectangle {
            Layout.fillWidth: true
            visible: root.leaving === null
            implicitHeight: Theme.metrics.controlRowHeight
            radius: Theme.shape.large
            color: ShellPalette.surface
            border.width: Theme.metrics.stroke
            border.color: ShellPalette.indicator

            RowLayout {
                anchors.fill: parent
                anchors.leftMargin: Theme.space.medium
                anchors.rightMargin: Theme.space.medium
                spacing: Theme.space.medium

                Text {
                    text: "\ue1a7"
                    color: root.adapter && root.adapter.enabled ? ShellPalette.foreground : ShellPalette.foregroundMuted
                    font.family: Theme.font.symbols
                    font.pixelSize: Theme.icon.medium
                }

                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: 0

                    Text {
                        Layout.fillWidth: true
                        text: "Bluetooth"
                        color: ShellPalette.foreground
                        font.family: Theme.font.plain
                        font.pixelSize: Theme.font.bodyLargeSize
                        font.weight: Theme.font.titleMediumWeight
                    }

                    Text {
                        Layout.fillWidth: true
                        text: root.adapter && root.adapter.enabled ? "On" : "Off"
                        color: ShellPalette.foregroundMuted
                        font.family: Theme.font.plain
                        font.pixelSize: Theme.font.bodySmallSize
                    }
                }

                MenuIconButton {
                    icon: "\ue5d5"
                    busy: root.adapter ? root.adapter.discovering : false
                    enabled: root.adapter && root.adapter.enabled
                    onActivated: root.rescan()
                }

                ToggleSwitch {
                    enabled: root.adapter !== null
                    checked: root.adapter ? root.adapter.enabled : false
                    onToggled: checked => {
                        root.adapter.enabled = checked;
                        root.adapter.discovering = checked;
                    }
                }
            }
        }

        Text {
            Layout.fillWidth: true
            Layout.fillHeight: true
            visible: root.leaving === null && (!root.adapter || !root.adapter.enabled || deviceModel.values.length === 0)
            text: !root.adapter ? "No Bluetooth adapter was found." : root.adapter.enabled ? "Searching for devices..." : "Turn on Bluetooth to see devices."
            color: ShellPalette.foregroundMuted
            horizontalAlignment: Text.AlignHCenter
            verticalAlignment: Text.AlignVCenter
            font.family: Theme.font.plain
            font.pixelSize: Theme.font.bodyMediumSize
        }

        MenuList {
            visible: root.leaving === null && root.adapter && root.adapter.enabled && deviceModel.values.length > 0
            spacing: Theme.metrics.listSpacing

            Repeater {
                model: deviceModel

                Rectangle {
                    id: device

                    required property var modelData

                    readonly property string name: modelData ? root.label(modelData) : ""
                    readonly property bool headset: modelData ? /headset|headphones|audio/.test(modelData.icon || "") : false
                    readonly property bool connected: modelData ? modelData.connected : false
                    readonly property bool paired: modelData ? modelData.paired : false
                    readonly property bool pairing: modelData ? modelData.pairing : false
                    readonly property bool connecting: modelData ? modelData.state === BluetoothDeviceState.Connecting : false
                    readonly property bool busy: modelData ? modelData.pairing || modelData.state === BluetoothDeviceState.Connecting || modelData.state === BluetoothDeviceState.Disconnecting : true
                    readonly property int battery: modelData && modelData.batteryAvailable ? Math.round((modelData.battery > 1 ? modelData.battery / 100 : modelData.battery) * 100) : -1

                    width: parent?.width ?? 0
                    height: Theme.metrics.controlRowHeight
                    radius: Theme.shape.large
                    color: device.connected ? ShellPalette.indicator : deviceArea.pressed ? Qt.alpha(ShellPalette.foreground, Theme.state.pressedOpacity) : deviceArea.containsMouse ? Qt.alpha(ShellPalette.foreground, Theme.state.hoverOpacity) : "transparent"

                    ActionArea {
                        id: deviceArea

                        enabled: !device.busy
                        cornerRadius: device.radius
                        onActivated: {
                            if (device.connected)
                                device.modelData.disconnect();
                            else if (device.paired)
                                device.modelData.connect();
                            else
                                root.pair(device.modelData);
                        }
                    }

                    RowLayout {
                        anchors.fill: parent
                        anchors.leftMargin: Theme.space.medium
                        anchors.rightMargin: Theme.space.medium
                        spacing: Theme.space.medium

                        Text {
                            text: device.headset ? "\ue310" : "\ue1a7"
                            color: ShellPalette.foreground
                            font.family: Theme.font.symbols
                            font.pixelSize: Theme.icon.medium
                        }

                        ColumnLayout {
                            Layout.fillWidth: true
                            spacing: 0

                            Text {
                                Layout.fillWidth: true
                                text: device.name
                                textFormat: Text.PlainText
                                color: ShellPalette.foreground
                                elide: Text.ElideRight
                                font.family: Theme.font.plain
                                font.pixelSize: Theme.font.bodyLargeSize
                                font.weight: device.connected ? Theme.font.titleMediumWeight : Theme.font.bodyLargeWeight
                            }

                            Text {
                                Layout.fillWidth: true
                                text: {
                                    if (device.pairing)
                                        return "Pairing...";
                                    if (device.connecting)
                                        return "Connecting...";
                                    if (device.connected)
                                        return device.battery >= 0 ? `Connected - ${device.battery}%` : "Connected";
                                    return device.paired ? "Paired" : "Available";
                                }
                                color: device.connected ? ShellPalette.foreground : ShellPalette.foregroundMuted
                                elide: Text.ElideRight
                                font.family: Theme.font.plain
                                font.pixelSize: Theme.font.bodySmallSize
                            }
                        }

                        Text {
                            text: device.connected ? "\ue5ca" : "\ue5cc"
                            color: device.connected ? ShellPalette.foreground : ShellPalette.foregroundMuted
                            font.family: Theme.font.symbols
                            font.pixelSize: Theme.icon.small
                        }

                        MenuIconButton {
                            visible: device.paired
                            icon: "\ue872"
                            onActivated: root.leaving = device.modelData
                        }
                    }
                }
            }
        }
    }
}
