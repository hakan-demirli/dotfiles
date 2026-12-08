import QtQuick

Rectangle {
    id: root

    property string icon: ""
    property string tooltip: ""
    property bool checked: false

    signal activated

    implicitWidth: Theme.metrics.touchTarget
    implicitHeight: Theme.metrics.touchTarget
    opacity: enabled ? 1 : Theme.opacity.muted
    radius: Theme.shape.large
    color: root.checked ? ShellPalette.indicator : area.pressed ? Qt.alpha(ShellPalette.foreground, Theme.state.pressedOpacity) : area.containsMouse ? Qt.alpha(ShellPalette.foreground, Theme.state.hoverOpacity) : ShellPalette.surface
    border.width: Theme.metrics.stroke
    border.color: ShellPalette.indicator

    Text {
        anchors.centerIn: parent
        text: root.icon
        color: root.checked ? ShellPalette.foreground : ShellPalette.foregroundMuted
        font.family: Theme.font.symbols
        font.pixelSize: Theme.icon.medium
    }

    MouseArea {
        id: area

        anchors.fill: parent
        enabled: root.enabled
        hoverEnabled: true
        cursorShape: enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
        onClicked: root.activated()
    }

    HoverTip {
        text: root.tooltip
        requested: area.containsMouse
        placement: "top"
    }
}
