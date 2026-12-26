pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts

Item {
    id: root

    readonly property int maximumRows: 8

    signal requestClose

    implicitWidth: Theme.metrics.menuWidth
    implicitHeight: content.implicitHeight + Theme.space.large * 2
    focus: true

    Keys.onEscapePressed: MenuTrail.back()

    Component.onCompleted: DeadlineService.refresh()

    ColumnLayout {
        id: content

        anchors.fill: parent
        anchors.margins: Theme.space.large
        spacing: Theme.space.small

        MenuHeader {
            Layout.fillWidth: true
            title: "Deadlines"
            subtitle: DeadlineService.summary
            onClose: root.requestClose()
        }

        Rectangle {
            Layout.fillWidth: true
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
                    text: "\ue922"
                    color: DeadlineService.timelineVisible ? ShellPalette.foreground : ShellPalette.foregroundMuted
                    font.family: Theme.font.symbols
                    font.pixelSize: Theme.icon.medium
                }

                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: 0

                    Text {
                        text: "On-screen timeline"
                        color: ShellPalette.foreground
                        font.family: Theme.font.plain
                        font.pixelSize: Theme.font.bodyLargeSize
                        font.weight: Theme.font.titleMediumWeight
                    }

                    Text {
                        text: DeadlineService.timelineVisible ? `Next ${DeadlineService.timelineDays} days, bottom edge, click-through` : "Hidden"
                        color: ShellPalette.foregroundMuted
                        font.family: Theme.font.plain
                        font.pixelSize: Theme.font.bodySmallSize
                    }
                }

                ToggleSwitch {
                    checked: DeadlineService.timelineVisible
                    onToggled: DeadlineService.toggleTimeline()
                }
            }
        }

        Text {
            Layout.fillWidth: true
            visible: DeadlineService.error.length > 0
            text: DeadlineService.updated > 0 ? `${DeadlineService.error}. Showing the copy from ${Qt.formatDateTime(new Date(DeadlineService.updated), "d MMM HH:mm")}.` : DeadlineService.error
            textFormat: Text.PlainText
            color: Theme.palette.m3error
            wrapMode: Text.Wrap
            font.family: Theme.font.plain
            font.pixelSize: Theme.font.bodySmallSize
        }

        Text {
            Layout.fillWidth: true
            Layout.topMargin: Theme.space.small
            Layout.bottomMargin: Theme.space.small
            visible: DeadlineService.loaded && DeadlineService.upcoming.length === 0
            text: `Nothing in the next ${DeadlineService.listDays} days`
            color: ShellPalette.foregroundMuted
            horizontalAlignment: Text.AlignHCenter
            font.family: Theme.font.plain
            font.pixelSize: Theme.font.bodyMediumSize
        }

        Repeater {
            model: DeadlineService.upcoming.slice(0, root.maximumRows)

            DeadlineRow {
                required property var modelData

                Layout.fillWidth: true
                deadline: modelData
            }
        }

        Text {
            Layout.fillWidth: true
            visible: DeadlineService.upcoming.length > root.maximumRows
            text: `${DeadlineService.upcoming.length - root.maximumRows} more in the deadlines calendar`
            color: ShellPalette.foregroundMuted
            horizontalAlignment: Text.AlignHCenter
            font.family: Theme.font.plain
            font.pixelSize: Theme.font.bodySmallSize
        }
    }
}
