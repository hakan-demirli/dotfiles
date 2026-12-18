pragma ComponentBehavior: Bound

import QtQuick

Rectangle {
    id: root

    property string menu: ""
    property bool navigating: false

    readonly property Item contentItem: content.item as Item

    signal requestClose
    signal requestMenu(string menu)

    Keys.onUpPressed: menuFocus.move(0, -1)
    Keys.onDownPressed: menuFocus.move(0, 1)
    Keys.onLeftPressed: menuFocus.move(-1, 0)
    Keys.onRightPressed: menuFocus.move(1, 0)

    implicitWidth: root.contentItem ? root.contentItem.implicitWidth : Theme.metrics.menuWidth
    implicitHeight: root.contentItem ? root.contentItem.implicitHeight : Theme.metrics.menuFallbackHeight

    radius: Theme.shape.large + Theme.space.large
    color: ShellPalette.background
    border.width: Theme.metrics.stroke
    border.color: ShellPalette.indicator
    clip: true

    MenuFocus {
        id: menuFocus

        scope: root.contentItem
        navigating: root.navigating
    }

    Loader {
        id: content

        anchors.fill: parent
        focus: true
        sourceComponent: {
            switch (root.menu) {
            case "control":
                return controlComponent;
            case "network":
                return networkComponent;
            case "bluetooth":
                return bluetoothComponent;
            case "audio":
                return audioComponent;
            case "microphone":
                return microphoneComponent;
            case "brightness":
                return brightnessComponent;
            case "battery":
                return batteryComponent;
            case "device":
                return deviceComponent;
            case "clock":
                return clockComponent;
            case "deadlines":
                return deadlinesComponent;
            case "notifications":
                return notificationsComponent;
            case "recording":
                return recordingComponent;
            case "power":
                return powerComponent;
            default:
                return null;
            }
        }
    }

    Component {
        id: controlComponent

        ControlPanel {
            onRequestClose: root.requestClose()
            onRequestMenu: menu => root.requestMenu(menu)
        }
    }

    Component {
        id: networkComponent

        NetworkPanel {
            onRequestClose: root.requestClose()
        }
    }

    Component {
        id: bluetoothComponent

        BluetoothPanel {
            onRequestClose: root.requestClose()
        }
    }

    Component {
        id: audioComponent

        AudioPanel {
            onRequestClose: root.requestClose()
        }
    }

    Component {
        id: brightnessComponent

        BrightnessPanel {
            onRequestClose: root.requestClose()
        }
    }

    Component {
        id: microphoneComponent

        AudioPanel {
            input: true
            onRequestClose: root.requestClose()
        }
    }

    Component {
        id: batteryComponent

        BatteryPanel {
            onRequestClose: root.requestClose()
        }
    }

    Component {
        id: deviceComponent

        DevicePanel {
            onRequestClose: root.requestClose()
        }
    }

    Component {
        id: clockComponent

        ClockPanel {
            onRequestClose: root.requestClose()
            onRequestMenu: menu => root.requestMenu(menu)
        }
    }

    Component {
        id: deadlinesComponent

        DeadlinePanel {
            onRequestClose: root.requestClose()
        }
    }

    Component {
        id: notificationsComponent

        NotificationPanel {
            onRequestClose: root.requestClose()
        }
    }

    Component {
        id: recordingComponent

        ScreenRecordPanel {
            onRequestClose: root.requestClose()
        }
    }

    Component {
        id: powerComponent

        PowerPanel {
            onRequestClose: root.requestClose()
        }
    }
}
