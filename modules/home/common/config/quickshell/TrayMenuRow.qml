import QtQuick
import QtQuick.Layouts
import Quickshell

Item {
    id: root

    required property QsMenuEntry entry

    signal activated

    implicitHeight: root.entry.isSeparator ? Theme.space.medium : Theme.metrics.buttonHeight

    Rectangle {
        visible: root.entry.isSeparator
        anchors.verticalCenter: parent.verticalCenter
        width: parent.width
        height: Theme.metrics.stroke
        color: ShellPalette.indicator
    }

    Rectangle {
        id: surface

        visible: !root.entry.isSeparator
        anchors.fill: parent
        radius: Theme.shape.medium
        color: area.pressed ? Qt.alpha(ShellPalette.foreground, Theme.state.pressedOpacity) : area.containsMouse ? Qt.alpha(ShellPalette.foreground, Theme.state.hoverOpacity) : "transparent"
        opacity: root.entry.enabled ? 1 : Theme.opacity.muted

        RowLayout {
            anchors.fill: parent
            anchors.leftMargin: Theme.space.medium
            anchors.rightMargin: Theme.space.medium
            spacing: Theme.space.medium

            Text {
                readonly property bool checked: root.entry.checkState === Qt.Checked

                visible: root.entry.buttonType !== QsMenuButtonType.None
                text: root.entry.buttonType === QsMenuButtonType.RadioButton ? checked ? "\ue837" : "\ue836" : checked ? "\ue834" : "\ue835"
                color: checked ? ShellPalette.foreground : ShellPalette.foregroundMuted
                font.family: Theme.font.symbols
                font.pixelSize: Theme.icon.small
            }

            TrayIcon {
                visible: root.entry.icon.length > 0
                Layout.preferredWidth: Theme.icon.small
                Layout.preferredHeight: Theme.icon.small
                icon: root.entry.icon
            }

            Text {
                Layout.fillWidth: true
                text: root.entry.text
                textFormat: Text.PlainText
                color: ShellPalette.foreground
                elide: Text.ElideRight
                font.family: Theme.font.plain
                font.pixelSize: Theme.font.bodyMediumSize
            }

            Text {
                visible: root.entry.hasChildren
                text: "\ue5cc"
                color: ShellPalette.foregroundMuted
                font.family: Theme.font.symbols
                font.pixelSize: Theme.icon.small
            }
        }

        ActionArea {
            id: area

            enabled: !root.entry.isSeparator && root.entry.enabled
            cornerRadius: surface.radius
            onActivated: root.activated()
        }
    }
}
