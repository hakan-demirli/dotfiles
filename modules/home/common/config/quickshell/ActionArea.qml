import QtQuick

MouseArea {
    id: root

    required property real cornerRadius

    signal activated

    anchors.fill: parent
    activeFocusOnTab: root.enabled
    hoverEnabled: true
    cursorShape: root.enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
    onClicked: root.activated()
    Keys.onReturnPressed: root.activated()
    Keys.onEnterPressed: root.activated()
    Keys.onSpacePressed: root.activated()

    FocusRing {
        cornerRadius: root.cornerRadius
    }
}
