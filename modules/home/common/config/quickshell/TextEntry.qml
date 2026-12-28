import QtQuick

Rectangle {
    id: root

    property string label: ""
    property bool secret: false
    property bool revealed: false
    property alias text: input.text
    property alias input: input

    signal accepted

    implicitWidth: Theme.metrics.menuWidth
    implicitHeight: Theme.metrics.textFieldHeight
    radius: Theme.shape.large
    color: ShellPalette.surface
    border.width: input.activeFocus ? Theme.metrics.focusStroke : Theme.metrics.stroke
    border.color: input.activeFocus ? ShellPalette.foreground : ShellPalette.indicator

    Text {
        anchors.fill: input
        visible: input.text.length === 0
        text: root.label
        textFormat: Text.PlainText
        color: ShellPalette.foregroundMuted
        elide: Text.ElideRight
        verticalAlignment: Text.AlignVCenter
        font: input.font
    }

    TextInput {
        id: input

        anchors.left: parent.left
        anchors.right: reveal.visible ? reveal.left : parent.right
        anchors.top: parent.top
        anchors.bottom: parent.bottom
        anchors.leftMargin: Theme.space.large
        anchors.rightMargin: Theme.space.large
        activeFocusOnTab: true
        clip: true
        color: ShellPalette.foreground
        selectionColor: ShellPalette.indicator
        selectedTextColor: ShellPalette.foreground
        verticalAlignment: TextInput.AlignVCenter
        echoMode: root.secret && !root.revealed ? TextInput.Password : TextInput.Normal
        inputMethodHints: root.secret ? Qt.ImhSensitiveData | Qt.ImhNoPredictiveText | Qt.ImhNoAutoUppercase : Qt.ImhNoPredictiveText | Qt.ImhNoAutoUppercase
        font.family: Theme.font.plain
        font.pixelSize: Theme.font.bodyLargeSize
        onAccepted: root.accepted()
    }

    MenuIconButton {
        id: reveal

        visible: root.secret
        anchors.right: parent.right
        anchors.rightMargin: Theme.space.small
        anchors.verticalCenter: parent.verticalCenter
        icon: root.revealed ? "\ue8f5" : "\ue8f4"
        onActivated: root.revealed = !root.revealed
    }
}
