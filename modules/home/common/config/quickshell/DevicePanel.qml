pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts

Item {
    id: root

    // The performance page takes the place of the other controls, so the menu fits on the screen.
    property bool tuning: false
    // The PC game in front, which takes a frame limit. An emulator limits its frames itself.
    readonly property bool frameLimitable: Launcher.game.length > 0 && (Launcher.item?.mangohud ?? false)
    // The limits that divide the refresh rate, so each frame stays on the screen for the same time.
    readonly property var frameLimits: {
        const rate = SystemActions.refreshRate;
        const limits = [60, 40, 30].filter(limit => rate <= 0 || limit < rate && rate % limit === 0);
        const current = root.frameLimitable ? HudService.limitOf(Launcher.game) : 0;
        if (current > 0 && !limits.includes(current))
            limits.push(current);
        return [0, ...limits.sort((a, b) => b - a)];
    }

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

    Keys.onEscapePressed: {
        if (tuning)
            tuning = false;
        else
            MenuTrail.back();
    }

    ColumnLayout {
        id: content

        anchors.fill: parent
        anchors.margins: Theme.space.large
        spacing: Theme.space.medium

        MenuHeader {
            Layout.fillWidth: true
            title: root.tuning ? "Performance" : "Device"
            showBack: root.tuning
            actions: [
                Text {
                    visible: root.tuning && BatteryService.watts > 0
                    text: `${BatteryService.watts.toFixed(1)} W`
                    color: ShellPalette.foregroundMuted
                    font.family: Theme.font.mono
                    font.pixelSize: Theme.font.bodyMediumSize
                }
            ]
            onBack: root.tuning = false
            onClose: root.requestClose()
        }

        RowLayout {
            Layout.fillWidth: true
            visible: SystemActions.powerProfileAvailable && !root.tuning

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

            MenuIconButton {
                visible: SystemActions.clockLimits.length > 0 || SystemActions.consoleShell
                icon: "\ue8b8"
                onActivated: root.tuning = true
            }
        }

        RowLayout {
            Layout.fillWidth: true
            visible: SystemActions.powerProfileAvailable && !root.tuning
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

        RowLayout {
            Layout.fillWidth: true
            visible: root.tuning && SystemActions.consoleShell

            SectionTitle {
                text: "Frame limit"
            }

            Text {
                text: root.frameLimitable ? Launcher.item.title : "Start a PC game to set its limit"
                color: ShellPalette.foregroundMuted
                elide: Text.ElideRight
                font.family: Theme.font.plain
                font.pixelSize: Theme.font.bodySmallSize
            }
        }

        RowLayout {
            Layout.fillWidth: true
            visible: root.tuning && SystemActions.consoleShell
            spacing: Theme.space.small

            Repeater {
                model: root.tuning ? root.frameLimits : []

                ChoiceButton {
                    required property int modelData

                    Layout.fillWidth: true
                    enabled: root.frameLimitable
                    text: modelData > 0 ? `${modelData} FPS` : "Off"
                    checked: root.frameLimitable && HudService.limitOf(Launcher.game) === modelData
                    onActivated: HudService.setLimit(Launcher.game, modelData)
                }
            }
        }

        SectionTitle {
            visible: root.tuning && SystemActions.consoleShell
            text: "Overlay"
        }

        RowLayout {
            Layout.fillWidth: true
            visible: root.tuning && SystemActions.consoleShell
            spacing: Theme.space.small

            Repeater {
                model: root.tuning ? [
                    {
                        name: "Off",
                        overlay: "off"
                    },
                    {
                        name: "FPS",
                        overlay: "fps"
                    },
                    {
                        name: "Full",
                        overlay: "full"
                    }
                ] : []

                ChoiceButton {
                    required property var modelData

                    Layout.fillWidth: true
                    text: modelData.name
                    checked: HudService.overlay === modelData.overlay
                    onActivated: HudService.setOverlay(modelData.overlay)
                }
            }
        }

        // The default button sits in the title row, so the page fits on the screen.
        // It is as wide as one frame limit button.
        RowLayout {
            Layout.fillWidth: true
            visible: root.tuning && SystemActions.clockLimits.length > 0

            SectionTitle {
                text: "Clock limits"
            }

            ChoiceButton {
                Layout.preferredWidth: (content.width - Theme.space.small * 3) / 4
                text: "Default"
                checked: !SystemActions.clockLimitsCustom
                onActivated: SystemActions.resetClockLimits()
            }
        }

        // The label and the frequency of each clock take the width of the widest one, so the sliders line up.
        TextMetrics {
            id: clockLabelWidth

            font.family: Theme.font.plain
            font.pixelSize: Theme.font.bodyMediumSize
            text: SystemActions.clockLimits.reduce((widest, clock) => clock.label.length > widest.length ? clock.label : widest, "")
        }

        TextMetrics {
            id: clockValueWidth

            font.family: Theme.font.mono
            font.pixelSize: Theme.font.bodyMediumSize
            text: "0.00 GHz"
        }

        Repeater {
            // A new list of the caps keeps the rows, so a slider keeps its focus while it moves.
            model: root.tuning ? SystemActions.clockLimits.length : 0

            RowLayout {
                id: clock

                required property int index
                readonly property var info: SystemActions.clockLimits[index] ?? {
                    name: "",
                    label: "",
                    frequencies: [],
                    limit: 0,
                    default: 0
                }
                readonly property int lastStep: info.frequencies.length - 1

                Layout.fillWidth: true
                spacing: Theme.space.medium

                Text {
                    Layout.preferredWidth: clockLabelWidth.advanceWidth
                    text: clock.info.label
                    color: ShellPalette.foreground
                    font.family: Theme.font.plain
                    font.pixelSize: Theme.font.bodyMediumSize
                }

                LevelSlider {
                    Layout.fillWidth: true
                    enabled: clock.lastStep > 0
                    step: clock.lastStep > 0 ? 1 / clock.lastStep : 1
                    value: clock.lastStep > 0 ? SystemActions.clockStep(clock.info) / clock.lastStep : 1
                    onMoved: value => SystemActions.setClockLimit(clock.info.name, clock.info.frequencies[Math.round(value * clock.lastStep)])
                }

                Text {
                    Layout.preferredWidth: clockValueWidth.advanceWidth
                    text: SystemActions.formatFrequency(clock.info.limit)
                    color: clock.info.limit === clock.info.default ? ShellPalette.foregroundMuted : ShellPalette.foreground
                    horizontalAlignment: Text.AlignRight
                    font.family: Theme.font.mono
                    font.pixelSize: Theme.font.bodyMediumSize
                }
            }
        }

        SectionTitle {
            visible: SystemActions.inputProfiles.length > 0 && !root.tuning
            text: "Controls"
        }

        RowLayout {
            Layout.fillWidth: true
            visible: SystemActions.inputProfiles.length > 0 && !root.tuning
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
            visible: SystemActions.lowLatencyAvailable && !root.tuning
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
            visible: SystemActions.boardCommands.includes("leds") && !root.tuning
            text: "Joystick lights"
        }

        RowLayout {
            Layout.fillWidth: true
            visible: SystemActions.boardCommands.includes("leds") && !root.tuning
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
            visible: SystemActions.boardCommands.includes("leds") && !root.tuning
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
