import QtQuick
import QtQuick.Layouts

// The rows of a menu. They scroll when the screen is too low for all of them.
Flickable {
    id: root

    default property alias rows: column.data
    property alias spacing: column.spacing
    // The ring of the focus is larger than its row.
    readonly property int ring: Theme.space.extraSmall

    Layout.fillWidth: true
    Layout.fillHeight: true
    Layout.preferredHeight: root.contentHeight
    Layout.margins: -root.ring
    contentHeight: column.implicitHeight + root.ring * 2
    clip: true
    boundsBehavior: Flickable.StopAtBounds

    Column {
        id: column

        x: root.ring
        y: root.ring
        width: root.width - root.ring * 2
        spacing: Theme.space.small
    }
}
