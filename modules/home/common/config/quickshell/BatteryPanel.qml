import QtQuick
import QtQuick.Layouts

Item {
    id: root

    signal requestClose

    implicitWidth: Theme.metrics.menuWidth
    implicitHeight: content.implicitHeight + Theme.space.large * 2
    focus: true

    Keys.onEscapePressed: MenuTrail.back()

    ColumnLayout {
        id: content

        anchors.fill: parent
        anchors.margins: Theme.space.large
        spacing: Theme.space.medium

        MenuHeader {
            Layout.fillWidth: true
            title: "Battery"
            subtitle: SystemActions.powerProfile === "unknown" ? BatteryService.status : `${BatteryService.status} - ${SystemActions.powerProfile}`
            onClose: root.requestClose()
        }

        Rectangle {
            Layout.fillWidth: true
            implicitHeight: Theme.metrics.batteryGaugeHeight
            radius: Theme.shape.large
            color: ShellPalette.surface
            border.width: Theme.metrics.stroke
            border.color: ShellPalette.indicator
            clip: true

            Rectangle {
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.bottom: parent.bottom
                height: parent.height * Math.max(0, Math.min(1, BatteryService.percentage / 100))
                color: ShellPalette.indicator

                Behavior on height {
                    NumberAnimation {
                        duration: Theme.duration.medium2
                        easing.type: Easing.OutCubic
                    }
                }
            }

            Column {
                anchors.centerIn: parent
                spacing: Theme.space.extraSmall

                Text {
                    anchors.horizontalCenter: parent.horizontalCenter
                    text: BatteryService.charging ? "\ue1a3" : "\ue1a4"
                    color: ShellPalette.foreground
                    font.family: Theme.font.symbols
                    font.pixelSize: Theme.icon.extraLarge
                }

                Text {
                    anchors.horizontalCenter: parent.horizontalCenter
                    text: `${BatteryService.percentage}%`
                    color: ShellPalette.foreground
                    font.family: Theme.font.mono
                    font.pixelSize: Theme.font.headlineMediumSize
                    font.weight: Theme.font.headlineMediumWeight
                }

                Text {
                    anchors.horizontalCenter: parent.horizontalCenter
                    text: BatteryService.detail
                    textFormat: Text.PlainText
                    color: ShellPalette.foregroundMuted
                    font.family: Theme.font.plain
                    font.pixelSize: Theme.font.bodyMediumSize
                }
            }
        }

        RowLayout {
            Layout.fillWidth: true
            visible: BatteryService.health >= 0

            Text {
                Layout.fillWidth: true
                text: "Health"
                color: ShellPalette.foregroundMuted
                font.family: Theme.font.plain
                font.pixelSize: Theme.font.bodyMediumSize
            }

            Text {
                text: `${BatteryService.health}%`
                color: ShellPalette.foreground
                font.family: Theme.font.mono
                font.pixelSize: Theme.font.bodyMediumSize
            }
        }

        Text {
            Layout.fillWidth: true
            visible: SystemActions.boardCommands.includes("charge-limit") && BatteryService.chargeLimit > 0
            text: "Charge limit"
            color: ShellPalette.foreground
            font.family: Theme.font.plain
            font.pixelSize: Theme.font.titleSmallSize
            font.weight: Theme.font.titleSmallWeight
        }

        RowLayout {
            Layout.fillWidth: true
            visible: SystemActions.boardCommands.includes("charge-limit") && BatteryService.chargeLimit > 0
            spacing: Theme.space.small

            Repeater {
                model: [
                    {
                        name: "80%",
                        limit: 80
                    },
                    {
                        name: "90%",
                        limit: 90
                    },
                    {
                        name: "Off",
                        limit: 100
                    }
                ]

                ChoiceButton {
                    required property var modelData

                    Layout.fillWidth: true
                    text: modelData.name
                    checked: BatteryService.chargeLimit === modelData.limit
                    onActivated: SystemActions.setChargeLimit(String(modelData.limit))
                }
            }
        }
    }
}
