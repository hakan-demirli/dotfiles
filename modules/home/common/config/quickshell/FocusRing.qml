import QtQuick

Rectangle {
    required property real cornerRadius

    anchors.fill: parent
    anchors.margins: -Theme.metrics.focusStroke * 2
    radius: cornerRadius + Theme.metrics.focusStroke * 2
    visible: parent.activeFocus
    color: "transparent"
    border.width: Theme.metrics.focusStroke
    border.color: ShellPalette.focus
}
