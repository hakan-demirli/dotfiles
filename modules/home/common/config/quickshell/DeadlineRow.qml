import QtQuick
import QtQuick.Layouts

Rectangle {
    id: root

    property var deadline: ({
            title: "",
            start: 0,
            end: 0,
            allDay: false
        })

    readonly property color tone: DeadlineService.colour(root.deadline)
    readonly property bool internal: DeadlineService.internal(root.deadline)

    implicitHeight: Theme.metrics.controlTileHeight
    radius: Theme.shape.large
    color: ShellPalette.surface
    border.width: Theme.metrics.stroke
    border.color: ShellPalette.indicator

    RowLayout {
        anchors.fill: parent
        anchors.leftMargin: Theme.space.medium
        anchors.rightMargin: Theme.space.medium
        spacing: Theme.space.medium

        Rectangle {
            implicitWidth: Theme.space.small
            implicitHeight: Theme.space.small
            radius: Theme.shape.full
            color: root.internal ? "transparent" : root.tone
            border.width: root.internal ? Theme.metrics.focusStroke : 0
            border.color: root.tone
        }

        ColumnLayout {
            Layout.fillWidth: true
            spacing: 0

            Text {
                Layout.fillWidth: true
                text: root.deadline.title
                textFormat: Text.PlainText
                color: ShellPalette.foreground
                elide: Text.ElideRight
                font.family: Theme.font.plain
                font.pixelSize: Theme.font.bodyLargeSize
                font.weight: Theme.font.titleMediumWeight
            }

            Text {
                Layout.fillWidth: true
                text: DeadlineService.when(root.deadline)
                textFormat: Text.PlainText
                color: ShellPalette.foregroundMuted
                elide: Text.ElideRight
                font.family: Theme.font.plain
                font.pixelSize: Theme.font.bodySmallSize
            }
        }

        Text {
            text: DeadlineService.status(root.deadline, true)
            textFormat: Text.PlainText
            color: root.tone
            font.family: Theme.font.plain
            font.pixelSize: Theme.font.labelLargeSize
            font.weight: Theme.font.labelLargeWeight
        }
    }
}
