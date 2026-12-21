pragma ComponentBehavior: Bound

import QtQuick

// The card of the game that starts, ends or failed. It grows from the tile of
// the game to the whole screen. The home screen and the curtain both draw it
// from the same state, so the picture is the same on either surface.
Item {
    id: root

    // The curtain takes the input of the card. The home screen only draws it.
    property bool interactive: false
    property int choice: 0

    readonly property var entry: Launcher.item
    readonly property real growth: Launcher.growth
    // The curtain shows the card as far as a finger pulled it up, or all of it.
    readonly property real cover: root.interactive && Launcher.pull > 0 ? Launcher.pull : 1
    readonly property bool starting: Launcher.phase === Launcher.Phase.Starting
    readonly property bool failed: Launcher.phase === Launcher.Phase.Failed
    readonly property var choices: root.failed ? ["Retry", "Back"] : root.starting ? ["Cancel"] : []

    function choose(choice) {
        if (root.starting)
            Launcher.quit();
        else if (!root.failed)
            return;
        else if (choice === 0)
            Launcher.retry();
        else
            Launcher.dismiss();
    }

    visible: root.entry !== null && root.growth > 0
    opacity: !root.interactive || Launcher.pull > 0 ? 1 : Launcher.veil

    onFailedChanged: root.choice = 0

    Keys.onLeftPressed: root.choice = 0
    Keys.onRightPressed: root.choice = 1
    Keys.onReturnPressed: root.choose(root.choice)
    Keys.onEnterPressed: root.choose(root.choice)
    Keys.onEscapePressed: Launcher.dismiss()

    // The card takes every touch, so none reaches the window behind it.
    MouseArea {
        anchors.fill: parent
        enabled: root.interactive
    }

    Rectangle {
        id: card

        x: Launcher.origin.x * (1 - root.growth)
        y: Launcher.origin.y * (1 - root.growth) + root.height * (1 - root.cover)
        width: Launcher.origin.width + (root.width - Launcher.origin.width) * root.growth
        height: Launcher.origin.height + (root.height - Launcher.origin.height) * root.growth
        radius: Theme.shape.small * (1 - root.growth)
        clip: true

        gradient: Gradient {
            GradientStop {
                position: 0
                color: Qt.darker(Theme.palette.m3primaryContainer, 1.4)
            }

            GradientStop {
                position: 1
                color: Theme.palette.m3surfaceContainerLowest
            }
        }

        Column {
            anchors.centerIn: parent
            width: root.width * 0.7
            spacing: Theme.space.large
            opacity: Math.max(0, root.growth * 2 - 1)

            Text {
                anchors.horizontalCenter: parent.horizontalCenter
                width: parent.width
                horizontalAlignment: Text.AlignHCenter
                text: root.entry?.title ?? ""
                textFormat: Text.PlainText
                color: ShellPalette.foreground
                elide: Text.ElideRight
                font.family: Theme.font.brand
                font.pixelSize: Theme.font.displaySmallSize
                font.weight: Theme.font.mediumWeight
            }

            Text {
                anchors.horizontalCenter: parent.horizontalCenter
                width: parent.width
                horizontalAlignment: Text.AlignHCenter
                wrapMode: Text.Wrap
                text: root.failed ? Launcher.error : Launcher.status.length > 0 ? Launcher.status : root.entry?.detail ?? ""
                textFormat: Text.PlainText
                color: root.failed ? Theme.palette.m3error : ShellPalette.foregroundMuted
                font.family: Theme.font.plain
                font.pixelSize: Theme.font.titleMediumSize
            }

            // The dots move while the game starts.
            Row {
                anchors.horizontalCenter: parent.horizontalCenter
                spacing: Theme.space.small
                visible: Launcher.busy

                Repeater {
                    model: 3

                    Rectangle {
                        id: dot

                        required property int index

                        width: Theme.space.small
                        height: Theme.space.small
                        radius: width / 2
                        color: ShellPalette.foreground
                        opacity: Theme.opacity.inactive

                        SequentialAnimation on opacity {
                            running: Launcher.busy && root.visible
                            loops: Animation.Infinite

                            PauseAnimation {
                                duration: dot.index * Theme.duration.short4
                            }

                            NumberAnimation {
                                to: 1
                                duration: Theme.duration.medium2
                            }

                            NumberAnimation {
                                to: Theme.opacity.inactive
                                duration: Theme.duration.medium2
                            }

                            PauseAnimation {
                                duration: (2 - dot.index) * Theme.duration.short4
                            }
                        }
                    }
                }
            }

            Row {
                anchors.horizontalCenter: parent.horizontalCenter
                spacing: Theme.space.large

                Repeater {
                    model: root.choices

                    Rectangle {
                        id: button

                        required property int index
                        required property string modelData

                        width: Theme.metrics.touchTarget * 3
                        height: Theme.metrics.primaryButtonHeight
                        radius: height / 2
                        color: root.failed && root.choice === button.index ? ShellPalette.focus : Qt.alpha(ShellPalette.foreground, Theme.opacity.low)

                        Text {
                            anchors.centerIn: parent
                            text: button.modelData
                            color: root.failed && root.choice === button.index ? Theme.palette.m3onPrimary : ShellPalette.foreground
                            font.family: Theme.font.plain
                            font.pixelSize: Theme.font.bodyLargeSize
                            font.weight: Theme.font.mediumWeight
                        }

                        TapHandler {
                            enabled: root.interactive
                            onTapped: root.choose(button.index)
                        }
                    }
                }
            }
        }
    }
}
