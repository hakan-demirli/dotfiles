import QtQuick

MouseArea {
    id: root

    required property real cornerRadius

    signal activated
    // The second action of an item, for the right button and the menu key.
    signal contextActivated

    anchors.fill: parent
    activeFocusOnTab: root.enabled
    hoverEnabled: true
    cursorShape: root.enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
    onClicked: mouse => {
        if (mouse.button === Qt.RightButton)
            root.contextActivated();
        else
            root.activated();
    }
    Keys.onReturnPressed: root.activated()
    Keys.onEnterPressed: root.activated()
    Keys.onSpacePressed: root.activated()
    Keys.onMenuPressed: root.contextActivated()

    FocusRing {
        cornerRadius: root.cornerRadius
    }
}
