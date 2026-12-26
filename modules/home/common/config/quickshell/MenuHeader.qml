import QtQuick
import QtQuick.Layouts

Item {
    id: root

    property string title: ""
    property string subtitle: ""
    // A page of a menu goes back to the menu itself.
    property bool showBack: false
    property alias actions: actionRow.data

    signal back
    signal close

    implicitHeight: Theme.metrics.menuHeaderHeight

    RowLayout {
        anchors.fill: parent
        spacing: Theme.space.small

        HeaderButton {
            visible: root.showBack || MenuTrail.hasUp
            icon: "\ue5c4"
            onActivated: root.showBack ? root.back() : MenuTrail.up()
        }

        Text {
            Layout.fillWidth: true
            text: root.title
            textFormat: Text.PlainText
            color: ShellPalette.foreground
            elide: Text.ElideRight
            font.family: Theme.font.plain
            font.pixelSize: Theme.font.titleMediumSize
            font.weight: Theme.font.titleMediumWeight
        }

        RowLayout {
            id: actionRow

            spacing: Theme.space.extraSmall
        }

        HeaderButton {
            icon: "\ue5cd"
            onActivated: root.close()
        }
    }
}
