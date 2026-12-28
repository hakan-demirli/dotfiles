import QtQuick
import QtQuick.Layouts

// A button that pings a host, with the answer in the column of the values.
RowLayout {
    id: root

    property string label: ""
    property real buttonWidth: 0
    property alias host: probe.host
    property alias device: probe.device

    height: Theme.metrics.compactButtonHeight

    PingProbe {
        id: probe
    }

    ChoiceButton {
        Layout.leftMargin: Theme.space.small
        implicitWidth: root.buttonWidth
        implicitHeight: Theme.metrics.compactButtonHeight - Theme.space.small
        enabled: !probe.running
        text: root.label
        onActivated: probe.start()
    }

    Text {
        Layout.fillWidth: true
        Layout.rightMargin: Theme.space.small
        text: probe.result
        color: ShellPalette.foreground
        horizontalAlignment: Text.AlignRight
        font.family: Theme.font.mono
        font.pixelSize: Theme.font.bodyMediumSize
    }
}
