import QtQuick

Rectangle {
    id: root

    property string text: ""
    property bool primary: false

    signal activated

    implicitWidth: label.implicitWidth + Theme.space.large * 2
    implicitHeight: Theme.metrics.buttonHeight
    opacity: root.enabled ? 1 : Theme.opacity.muted
    radius: Theme.shape.full
    color: root.primary ? area.pressed ? ShellPalette.foregroundMuted : ShellPalette.foreground : area.pressed ? Qt.alpha(ShellPalette.foreground, Theme.state.pressedOpacity) : area.containsMouse ? Qt.alpha(ShellPalette.foreground, Theme.state.hoverOpacity) : ShellPalette.surface
    border.width: Theme.metrics.stroke
    border.color: ShellPalette.indicator

    Text {
        id: label

        anchors.centerIn: parent
        text: root.text
        textFormat: Text.PlainText
        color: root.primary ? ShellPalette.background : ShellPalette.foreground
        font.family: Theme.font.plain
        font.pixelSize: Theme.font.labelLargeSize
        font.weight: Theme.font.labelLargeWeight
    }

    ActionArea {
        id: area

        cornerRadius: root.radius
        onActivated: root.activated()
    }
}
