import QtQuick

Rectangle {
    id: root

    property string icon: ""
    property bool busy: false

    signal activated

    implicitWidth: Theme.metrics.iconButtonSize
    implicitHeight: Theme.metrics.iconButtonSize
    radius: Theme.shape.full
    color: area.pressed ? Qt.alpha(ShellPalette.foreground, Theme.state.pressedOpacity) : area.containsMouse ? Qt.alpha(ShellPalette.foreground, Theme.state.hoverOpacity) : "transparent"

    Text {
        id: glyph

        anchors.centerIn: parent
        text: root.icon
        color: root.enabled ? ShellPalette.foreground : ShellPalette.foregroundMuted
        font.family: Theme.font.symbols
        font.pixelSize: Theme.icon.medium

        RotationAnimator on rotation {
            from: 0
            to: 360
            duration: Theme.duration.extraLong3
            loops: Animation.Infinite
            running: root.busy
        }
    }

    MouseArea {
        id: area

        anchors.fill: parent
        enabled: root.enabled
        hoverEnabled: true
        cursorShape: enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
        onClicked: root.activated()
    }
}
