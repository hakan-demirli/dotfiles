pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import Quickshell

Item {
    id: root

    readonly property string dateLabel: Qt.formatDate(clock.date, "dddd, d MMMM yyyy")
    readonly property int deadlineRows: 3

    signal requestClose
    signal requestMenu(string menu)

    implicitWidth: Theme.metrics.menuWidth
    implicitHeight: content.implicitHeight + Theme.space.large * 2
    focus: true

    Keys.onEscapePressed: MenuTrail.back()

    SystemClock {
        id: clock

        precision: SystemClock.Seconds
    }

    ColumnLayout {
        id: content

        anchors.fill: parent
        anchors.margins: Theme.space.large
        spacing: Theme.space.medium

        MenuHeader {
            Layout.fillWidth: true
            title: "Time"
            subtitle: root.dateLabel
            onClose: root.requestClose()
        }

        Rectangle {
            Layout.fillWidth: true
            Layout.fillHeight: true
            implicitHeight: clockStack.implicitHeight + Theme.space.extraLarge * 2
            radius: Theme.shape.large
            color: ShellPalette.surface
            border.width: Theme.metrics.stroke
            border.color: ShellPalette.indicator

            Column {
                id: clockStack

                anchors.centerIn: parent
                spacing: Theme.space.small

                Row {
                    anchors.horizontalCenter: parent.horizontalCenter
                    spacing: Theme.space.medium

                    Repeater {
                        model: [Qt.formatTime(clock.date, "HH"), Qt.formatTime(clock.date, "mm"),]

                        Text {
                            required property string modelData

                            text: modelData
                            color: ShellPalette.foreground
                            font.family: Theme.font.mono
                            font.pixelSize: Theme.font.displayMediumLine
                            font.weight: Theme.font.boldWeight
                        }
                    }
                }

                Text {
                    anchors.horizontalCenter: parent.horizontalCenter
                    text: root.dateLabel
                    color: ShellPalette.foregroundMuted
                    font.family: Theme.font.plain
                    font.pixelSize: Theme.font.bodyMediumSize
                    font.weight: Theme.font.bodyMediumWeight
                }
            }
        }

        ColumnLayout {
            Layout.fillWidth: true
            spacing: Theme.space.small

            Text {
                Layout.fillWidth: true
                text: "Deadlines"
                color: ShellPalette.foregroundMuted
                font.family: Theme.font.plain
                font.pixelSize: Theme.font.labelMediumSize
                font.weight: Theme.font.labelMediumWeight
            }

            Text {
                Layout.fillWidth: true
                visible: DeadlineService.upcoming.length === 0
                text: DeadlineService.summary
                textFormat: Text.PlainText
                color: ShellPalette.foregroundMuted
                elide: Text.ElideRight
                font.family: Theme.font.plain
                font.pixelSize: Theme.font.bodyMediumSize
            }

            Repeater {
                model: DeadlineService.upcoming.slice(0, root.deadlineRows)

                DeadlineRow {
                    required property var modelData

                    Layout.fillWidth: true
                    deadline: modelData
                }
            }

            ChoiceButton {
                Layout.fillWidth: true
                text: DeadlineService.upcoming.length > root.deadlineRows ? `All deadlines (${DeadlineService.upcoming.length})` : "All deadlines"
                onActivated: root.requestMenu("deadlines")
            }
        }
    }
}
