import QtQuick
import QtQuick.Layouts

Item {
    id: root

    property int pendingPercent: -1

    readonly property int actualPercent: Math.max(BrightnessService.percent, 0)
    readonly property int shownPercent: pendingPercent >= 0 ? pendingPercent : actualPercent

    signal requestClose

    implicitWidth: Theme.metrics.menuWidth
    implicitHeight: content.implicitHeight + Theme.space.large * 2
    focus: true

    function queueBrightness(value) {
        pendingPercent = Math.round(value * 100);
        applyTimer.restart();
    }

    Keys.onEscapePressed: MenuTrail.back()

    Connections {
        target: BrightnessService

        function onApplied() {
            refreshTimer.restart();
        }
    }

    Timer {
        id: applyTimer

        interval: 50
        onTriggered: BrightnessService.setPercent(root.pendingPercent)
    }

    Timer {
        id: refreshTimer

        interval: 120
        onTriggered: {
            BrightnessService.refresh();
            root.pendingPercent = -1;
        }
    }

    ColumnLayout {
        id: content

        anchors.fill: parent
        anchors.margins: Theme.space.large
        spacing: Theme.space.medium

        MenuHeader {
            Layout.fillWidth: true
            title: "Display"
            subtitle: `${root.shownPercent}%`
            onClose: root.requestClose()
        }

        Rectangle {
            Layout.fillWidth: true
            implicitHeight: Theme.metrics.mediaControlHeight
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
                    text: "\ue3ac"
                    color: ShellPalette.foreground
                    font.family: Theme.font.symbols
                    font.pixelSize: Theme.icon.large
                }

                LevelSlider {
                    Layout.fillWidth: true
                    value: root.shownPercent / 100
                    onMoved: value => root.queueBrightness(value)
                }

                Text {
                    Layout.preferredWidth: Theme.metrics.percentageLabelWidth
                    text: `${root.shownPercent}%`
                    color: ShellPalette.foreground
                    horizontalAlignment: Text.AlignRight
                    font.family: Theme.font.mono
                    font.pixelSize: Theme.font.bodyMediumSize
                }
            }
        }

        RowLayout {
            Layout.fillWidth: true
            visible: SystemActions.refreshRate > 0

            Text {
                Layout.fillWidth: true
                text: "Refresh rate"
                color: ShellPalette.foreground
                font.family: Theme.font.plain
                font.pixelSize: Theme.font.titleSmallSize
                font.weight: Theme.font.titleSmallWeight
            }

            Text {
                text: `${SystemActions.refreshRate} Hz`
                color: ShellPalette.foregroundMuted
                font.family: Theme.font.mono
                font.pixelSize: Theme.font.bodySmallSize
            }
        }

        RowLayout {
            Layout.fillWidth: true
            visible: SystemActions.refreshMinRate < SystemActions.refreshMaxRate
            spacing: Theme.space.small

            ChoiceButton {
                Layout.fillWidth: true
                text: "Auto"
                checked: SystemActions.refreshPolicy === "auto"
                onActivated: SystemActions.setRefreshPolicy("auto")
            }

            ChoiceButton {
                Layout.fillWidth: true
                text: `${SystemActions.refreshMinRate} Hz`
                checked: SystemActions.refreshPolicy === "min"
                onActivated: SystemActions.setRefreshPolicy("min")
            }

            ChoiceButton {
                Layout.fillWidth: true
                text: `${SystemActions.refreshMaxRate} Hz`
                checked: SystemActions.refreshPolicy === "max"
                onActivated: SystemActions.setRefreshPolicy("max")
            }
        }

        Rectangle {
            Layout.fillWidth: true
            visible: SystemActions.tabletLockAvailable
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
                    text: "\ue32f"
                    color: SystemActions.tabletLocked ? ShellPalette.foreground : ShellPalette.foregroundMuted
                    font.family: Theme.font.symbols
                    font.pixelSize: Theme.icon.medium
                }

                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: 0

                    Text {
                        text: "Tablet mode"
                        color: ShellPalette.foreground
                        font.family: Theme.font.plain
                        font.pixelSize: Theme.font.bodyLargeSize
                        font.weight: Theme.font.titleMediumWeight
                    }

                    Text {
                        text: SystemActions.tabletLocked ? "Locked" : "Automatic"
                        color: ShellPalette.foregroundMuted
                        font.family: Theme.font.plain
                        font.pixelSize: Theme.font.bodySmallSize
                    }
                }

                ToggleSwitch {
                    checked: SystemActions.tabletLocked
                    onToggled: SystemActions.toggleTabletLock()
                }
            }
        }
    }
}
