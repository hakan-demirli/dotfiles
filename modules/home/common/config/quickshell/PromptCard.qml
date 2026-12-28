pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts

Rectangle {
    id: root

    property var values: ({})
    readonly property bool complete: PromptService.fields.every(field => (root.values[field.name] ?? "").length > 0)

    implicitWidth: Theme.metrics.menuWidth
    implicitHeight: content.implicitHeight + Theme.space.extraLarge * 2
    radius: Theme.shape.extraLarge
    color: ShellPalette.background
    border.width: Theme.metrics.stroke
    border.color: ShellPalette.indicator
    focus: true

    Keys.onEscapePressed: PromptService.cancel()
    Keys.onReturnPressed: root.submit()
    Keys.onEnterPressed: root.submit()

    function reset(): void {
        const values = {};
        for (const field of PromptService.fields)
            values[field.name] = field.value;
        root.values = values;
        Qt.callLater(root.focusFirst);
    }

    function focusFirst(): void {
        const first = entries.itemAt(0) as TextEntry;
        if (first)
            first.input.forceActiveFocus();
        else
            root.forceActiveFocus();
    }

    function store(name: string, text: string): void {
        root.values = Object.assign({}, root.values, {
            [name]: text
        });
    }

    function submit(): void {
        if (!root.complete || !PromptService.acceptable)
            return;
        const values = root.values;
        root.values = {};
        PromptService.submit(values);
    }

    Component.onCompleted: root.reset()

    Connections {
        target: PromptService

        function onKeyChanged() {
            root.reset();
        }

        function onFieldsChanged() {
            root.reset();
        }
    }

    ColumnLayout {
        id: content

        anchors.left: parent.left
        anchors.right: parent.right
        anchors.verticalCenter: parent.verticalCenter
        anchors.margins: Theme.space.extraLarge
        spacing: Theme.space.large

        Text {
            Layout.alignment: Qt.AlignHCenter
            text: PromptService.icon
            color: ShellPalette.foreground
            font.family: Theme.font.symbols
            font.pixelSize: Theme.icon.extraLarge
        }

        Text {
            Layout.fillWidth: true
            text: PromptService.title
            textFormat: Text.PlainText
            color: ShellPalette.foreground
            horizontalAlignment: Text.AlignHCenter
            wrapMode: Text.Wrap
            font.family: Theme.font.plain
            font.pixelSize: Theme.font.titleLargeSize
        }

        Text {
            Layout.fillWidth: true
            visible: text.length > 0
            text: PromptService.message
            textFormat: Text.PlainText
            color: ShellPalette.foregroundMuted
            horizontalAlignment: Text.AlignHCenter
            wrapMode: Text.Wrap
            font.family: Theme.font.plain
            font.pixelSize: Theme.font.bodyMediumSize
        }

        Text {
            Layout.fillWidth: true
            visible: PromptService.code.length > 0
            text: PromptService.code
            textFormat: Text.PlainText
            color: ShellPalette.foreground
            horizontalAlignment: Text.AlignHCenter
            font.family: Theme.font.mono
            font.pixelSize: Theme.font.displaySmallSize
        }

        Repeater {
            id: entries

            model: PromptService.fields

            TextEntry {
                required property var modelData

                Layout.fillWidth: true
                label: modelData.label
                secret: modelData.secret
                text: modelData.value
                onTextChanged: root.store(modelData.name, text)
                onAccepted: root.submit()
            }
        }

        Text {
            Layout.fillWidth: true
            visible: text.length > 0
            text: PromptService.note || (PromptService.failed ? "That did not work. Try again." : "")
            textFormat: Text.PlainText
            color: PromptService.failed ? Theme.palette.m3error : ShellPalette.foregroundMuted
            horizontalAlignment: Text.AlignHCenter
            wrapMode: Text.Wrap
            font.family: Theme.font.plain
            font.pixelSize: Theme.font.bodyMediumSize
        }

        RowLayout {
            Layout.alignment: Qt.AlignRight
            spacing: Theme.space.small

            PromptButton {
                text: "Cancel"
                onActivated: PromptService.cancel()
            }

            PromptButton {
                visible: PromptService.acceptable
                enabled: root.complete
                primary: true
                text: PromptService.accept
                onActivated: root.submit()
            }
        }
    }
}
