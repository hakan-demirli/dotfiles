import QtQuick

Rectangle {
    id: root

    property string icon: ""
    property string badge: ""
    property string tooltip: ""

    signal activated

    implicitWidth: Theme.metrics.headerButtonSize
    implicitHeight: Theme.metrics.headerButtonSize
    radius: Theme.shape.full
    color: area.pressed ? Qt.alpha(ShellPalette.foreground, Theme.state.pressedOpacity) : area.containsMouse ? Qt.alpha(ShellPalette.foreground, Theme.state.hoverOpacity) : "transparent"

    Text {
        anchors.centerIn: parent
        text: root.icon
        color: ShellPalette.foreground
        font.family: Theme.font.symbols
        font.pixelSize: Theme.icon.small
    }

    Rectangle {
        visible: root.badge.length > 0
        anchors.top: parent.top
        anchors.right: parent.right
        width: Math.max(height, count.implicitWidth + Theme.space.extraSmall * 2)
        height: Theme.font.labelSmallLine
        radius: Theme.shape.full
        color: Theme.palette.m3error

        Text {
            id: count

            anchors.centerIn: parent
            text: root.badge
            color: Theme.palette.m3onError
            font.family: Theme.font.plain
            font.pixelSize: Theme.font.labelSmallSize
            font.weight: Theme.font.labelSmallWeight
        }
    }

    MouseArea {
        id: area

        anchors.fill: parent
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        onClicked: root.activated()
    }

    HoverTip {
        text: root.tooltip
        requested: area.containsMouse
    }
}
