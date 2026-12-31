import QtQuick
import QtQuick.Layouts

// The last question before an action that is hard to undo.
ColumnLayout {
    id: root

    property string icon: ""
    property string title: ""
    property string prompt: ""
    // Another way out, for an action that has one.
    property string alternative: ""

    signal cancelled
    signal alternativeChosen
    signal confirmed

    spacing: Theme.space.medium

    Rectangle {
        Layout.fillWidth: true
        Layout.fillHeight: true
        implicitHeight: question.implicitHeight + Theme.space.large * 2
        radius: Theme.shape.large
        color: ShellPalette.surface
        border.width: Theme.metrics.stroke
        border.color: ShellPalette.indicator

        ColumnLayout {
            id: question

            anchors.centerIn: parent
            width: parent.width - Theme.space.extraLarge * 2
            spacing: Theme.space.small

            Text {
                Layout.alignment: Qt.AlignHCenter
                text: root.icon
                color: ShellPalette.foreground
                font.family: Theme.font.symbols
                font.pixelSize: Theme.icon.hero
            }

            Text {
                Layout.fillWidth: true
                text: root.title
                textFormat: Text.PlainText
                color: ShellPalette.foreground
                horizontalAlignment: Text.AlignHCenter
                font.family: Theme.font.plain
                font.pixelSize: Theme.font.titleLargeSize
                font.weight: Theme.font.titleLargeWeight
            }

            Text {
                Layout.fillWidth: true
                text: root.prompt
                textFormat: Text.PlainText
                color: ShellPalette.foregroundMuted
                horizontalAlignment: Text.AlignHCenter
                wrapMode: Text.Wrap
                font.family: Theme.font.plain
                font.pixelSize: Theme.font.bodyMediumSize
            }
        }
    }

    RowLayout {
        Layout.fillWidth: true
        spacing: Theme.space.small

        ChoiceButton {
            Layout.fillWidth: true
            text: "Cancel"
            onActivated: root.cancelled()
        }

        ChoiceButton {
            Layout.fillWidth: true
            visible: root.alternative.length > 0
            text: root.alternative
            onActivated: root.alternativeChosen()
        }

        ChoiceButton {
            Layout.fillWidth: true
            text: root.title
            checked: true
            onActivated: root.confirmed()
        }
    }
}
