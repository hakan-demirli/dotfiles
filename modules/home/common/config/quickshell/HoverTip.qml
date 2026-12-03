import QtQuick
import Quickshell

Rectangle {
    id: root

    property string text: ""
    property bool requested: false
    property string placement: "left"

    property point origin: Qt.point(0, 0)

    readonly property bool shown: requested && delay.ready && text.length > 0
    readonly property Item windowItem: QsWindow.contentItem
    readonly property real preferredX: placement === "top" ? (parent.width - width) / 2 : -width - Theme.space.small
    readonly property real preferredY: placement === "top" ? -height - Theme.space.small : (parent.height - height) / 2

    width: Math.min(label.implicitWidth + Theme.space.large, Theme.metrics.tooltipMaximumWidth)
    height: Math.max(Theme.metrics.tooltipMinimumHeight, label.implicitHeight + Theme.space.medium)
    x: root.windowItem ? Math.max(-root.origin.x, Math.min(root.windowItem.width - root.origin.x - width, root.preferredX)) : root.preferredX
    y: root.windowItem ? Math.max(-root.origin.y, Math.min(root.windowItem.height - root.origin.y - height, root.preferredY)) : root.preferredY
    z: Theme.metrics.overlayZ
    visible: opacity > 0
    opacity: shown ? 1 : 0

    radius: Theme.shape.small
    color: ShellPalette.surface
    border.width: Theme.metrics.stroke
    border.color: ShellPalette.indicator

    onRequestedChanged: {
        if (requested)
            delay.restart();
        else
            delay.ready = false;
    }

    Behavior on opacity {
        NumberAnimation {
            duration: Theme.duration.short2
            easing.type: Easing.OutCubic
        }
    }

    Timer {
        id: delay

        property bool ready: false

        interval: Theme.duration.medium4
        onTriggered: {
            if (root.windowItem)
                root.origin = root.parent.mapToItem(root.windowItem, 0, 0);
            ready = true;
        }
    }

    Text {
        id: label

        anchors.fill: parent
        anchors.leftMargin: Theme.space.small
        anchors.rightMargin: Theme.space.small
        verticalAlignment: Text.AlignVCenter
        horizontalAlignment: Text.AlignHCenter
        elide: Text.ElideRight
        text: root.text
        textFormat: Text.PlainText
        color: ShellPalette.foreground
        font.family: Theme.font.plain
        font.pixelSize: Theme.font.labelSmallSize
        font.weight: Theme.font.labelSmallWeight
    }
}
