import QtQuick
import QtQuick.Layouts

Item {
    id: root

    signal requestClose

    component SectionTitle: Text {
        Layout.fillWidth: true
        color: ShellPalette.foreground
        font.family: Theme.font.plain
        font.pixelSize: Theme.font.titleSmallSize
        font.weight: Theme.font.titleSmallWeight
    }

    implicitWidth: Theme.metrics.menuWidth
    implicitHeight: content.implicitHeight + Theme.space.large * 2
    focus: true

    Keys.onEscapePressed: requestClose()

    ColumnLayout {
        id: content

        anchors.fill: parent
        anchors.margins: Theme.space.large
        spacing: Theme.space.medium

        MenuHeader {
            Layout.fillWidth: true
            title: "Device"
            onClose: root.requestClose()
        }

        RowLayout {
            Layout.fillWidth: true
            visible: SystemActions.powerProfileAvailable

            SectionTitle {
                text: "Performance"
            }

            Text {
                text: {
                    const temperature = SystemActions.temperature > 0 ? `${SystemActions.temperature} °C` : "";
                    const fan = SystemActions.fanAvailable ? SystemActions.fanRpm > 0 ? `${SystemActions.fanRpm} RPM` : "Fan idle" : "";
                    return [temperature, fan].filter(part => part.length > 0).join(" - ");
                }
                color: ShellPalette.foregroundMuted
                font.family: Theme.font.mono
                font.pixelSize: Theme.font.bodySmallSize
            }
        }

        RowLayout {
            Layout.fillWidth: true
            visible: SystemActions.powerProfileAvailable
            spacing: Theme.space.small

            Repeater {
                model: ["turbo", "balanced", "silent"]

                ChoiceButton {
                    required property string modelData

                    Layout.fillWidth: true
                    text: modelData.charAt(0).toUpperCase() + modelData.slice(1)
                    checked: SystemActions.powerProfile === modelData
                    onActivated: SystemActions.setPowerProfile(modelData)
                }
            }
        }

        SectionTitle {
            visible: SystemActions.inputProfiles.length > 0
            text: "Controls"
        }

        RowLayout {
            Layout.fillWidth: true
            visible: SystemActions.inputProfiles.length > 0
            spacing: Theme.space.small

            Repeater {
                model: SystemActions.inputProfiles

                ChoiceButton {
                    required property var modelData

                    Layout.fillWidth: true
                    text: modelData.name
                    checked: SystemActions.inputProfile === modelData.id
                    onActivated: SystemActions.setInputProfile(modelData.id)
                }
            }
        }

        Rectangle {
            Layout.fillWidth: true
            visible: SystemActions.lowLatencyAvailable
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
                    text: "\ue9e4"
                    color: SystemActions.lowLatency ? ShellPalette.foreground : ShellPalette.foregroundMuted
                    font.family: Theme.font.symbols
                    font.pixelSize: Theme.icon.medium
                }

                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: 0

                    Text {
                        text: "Low latency"
                        color: ShellPalette.foreground
                        font.family: Theme.font.plain
                        font.pixelSize: Theme.font.bodyLargeSize
                        font.weight: Theme.font.titleMediumWeight
                    }

                    Text {
                        text: SystemActions.lowLatency ? "Full-rate input polling" : "Slower polling while idle saves power"
                        color: ShellPalette.foregroundMuted
                        font.family: Theme.font.plain
                        font.pixelSize: Theme.font.bodySmallSize
                    }
                }

                ToggleSwitch {
                    checked: SystemActions.lowLatency
                    onToggled: SystemActions.toggleLowLatency()
                }
            }
        }

        SectionTitle {
            visible: SystemActions.boardCommands.includes("leds")
            text: "Joystick lights"
        }

        RowLayout {
            Layout.fillWidth: true
            visible: SystemActions.boardCommands.includes("leds")
            spacing: Theme.space.small

            Repeater {
                model: [
                    {
                        name: "Off",
                        color: "off"
                    },
                    {
                        name: "White",
                        color: "ffffff"
                    },
                    {
                        name: "Red",
                        color: "ff0000"
                    },
                    {
                        name: "Blue",
                        color: "0040ff"
                    },
                    {
                        name: "Purple",
                        color: "bd93f9"
                    }
                ]

                ChoiceButton {
                    required property var modelData

                    Layout.fillWidth: true
                    text: modelData.name
                    checked: modelData.color === "off" ? SystemActions.joystickLedBrightness === 0 : SystemActions.joystickLedBrightness > 0 && SystemActions.joystickLedColor === modelData.color
                    onActivated: SystemActions.setJoystickLeds(modelData.color)
                }
            }
        }

        RowLayout {
            Layout.fillWidth: true
            visible: SystemActions.boardCommands.includes("leds")
            spacing: Theme.space.medium

            LevelSlider {
                Layout.fillWidth: true
                enabled: SystemActions.joystickLedColor.length > 0
                value: SystemActions.joystickLedBrightness / 100
                onMoved: value => SystemActions.setJoystickLedBrightness(Math.round(value * 100))
            }

            Text {
                Layout.preferredWidth: Theme.metrics.percentageLabelWidth
                text: `${SystemActions.joystickLedBrightness}%`
                color: ShellPalette.foreground
                horizontalAlignment: Text.AlignRight
                font.family: Theme.font.mono
                font.pixelSize: Theme.font.bodyMediumSize
            }
        }
    }
}
