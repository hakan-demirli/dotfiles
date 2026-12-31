pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Effects
import Quickshell.Widgets

// The card of the game that starts, ends, failed or is blocked. It grows from
// the cover of the game to the whole screen, and the cover becomes the wide
// picture of the game on the way. The home screen and the curtain both draw it
// from the same state, so the picture is the same on either surface.
Item {
    id: root

    // The curtain takes the input of the card. The home screen only draws it.
    property bool interactive: false
    property int choice: 0

    readonly property var entry: Launcher.item
    readonly property real growth: Launcher.growth
    readonly property bool failed: Launcher.phase === Launcher.Phase.Failed
    readonly property string message: {
        switch (Launcher.phase) {
        case Launcher.Phase.Blocked:
            return `${OpenGames.other(root.entry)} is open on ${root.entry.host}. If you end it, you can lose progress that you did not save.`;
        case Launcher.Phase.Failed:
            return Launcher.error;
        default:
            return Launcher.status.length > 0 ? Launcher.status : root.entry?.detail ?? "";
        }
    }
    // The buttons of the card. No first button ends a game that the host has open.
    readonly property var choices: {
        const leave = {
            text: "Leave stream",
            activate: () => Launcher.leave()
        };
        switch (Launcher.phase) {
        case Launcher.Phase.Blocked:
            return [
                {
                    text: "Back",
                    activate: () => Launcher.dismiss()
                },
                {
                    text: "End and start",
                    activate: () => Launcher.replace()
                }
            ];
        case Launcher.Phase.Failed:
            return [
                {
                    text: "Retry",
                    activate: () => Launcher.retry()
                },
                ...(Launcher.held ? [leave] : []),
                {
                    text: Launcher.held ? "End game" : "Back",
                    activate: () => Launcher.dismiss()
                }
            ];
        case Launcher.Phase.Starting:
            return [...(Launcher.held ? [leave] : []),
                {
                    text: Launcher.held ? "End game" : "Cancel",
                    activate: () => Launcher.quit()
                }
            ];
        default:
            return [];
        }
    }

    visible: root.entry !== null && root.growth > 0
    opacity: root.interactive ? Launcher.veil : 1

    onChoicesChanged: root.choice = 0

    Keys.onLeftPressed: root.choice = Math.max(0, root.choice - 1)
    Keys.onRightPressed: root.choice = Math.min(root.choices.length - 1, root.choice + 1)
    Keys.onReturnPressed: root.choices[root.choice]?.activate()
    Keys.onEnterPressed: root.choices[root.choice]?.activate()
    // The game of a lost stream still runs, so only its button ends it.
    Keys.onEscapePressed: {
        if (Launcher.held)
            Launcher.leave();
        else
            Launcher.dismiss();
    }

    // The card takes every touch, so none reaches the window behind it.
    MouseArea {
        anchors.fill: parent
        enabled: root.interactive
    }

    ClippingRectangle {
        id: card

        x: Launcher.origin.x * (1 - root.growth)
        y: Launcher.origin.y * (1 - root.growth)
        width: Launcher.origin.width + (root.width - Launcher.origin.width) * root.growth
        height: Launcher.origin.height + (root.height - Launcher.origin.height) * root.growth
        radius: Theme.shape.medium * (1 - root.growth)
        color: Theme.palette.m3surfaceContainerLowest

        Rectangle {
            anchors.fill: parent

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
        }

        // The cover is the card at its start. It is too small for the whole screen, so it goes while the card grows.
        Image {
            anchors.fill: parent
            opacity: 1 - root.growth
            source: root.entry?.art ? `file://${root.entry.art}` : ""
            fillMode: Image.PreserveAspectCrop
        }

        // The wide picture comes in while the card grows, and comes a little closer.
        Image {
            id: wide

            width: Math.round(height * 1920 / 620)
            height: parent.height
            x: (parent.width - width) * 0.62
            opacity: Math.max(0, Math.min(1, root.growth * 2.2 - 0.5))
            scale: 1.1 - 0.1 * root.growth
            source: root.entry?.hero ? `file://${root.entry.hero}` : ""
            sourceSize.height: root.height * 2
            asynchronous: true
        }

        Rectangle {
            anchors.fill: parent
            color: Qt.alpha(Theme.palette.m3scrim, 0.5 * root.growth)
        }

        Column {
            anchors.centerIn: parent
            width: root.width * 0.7
            spacing: Theme.space.large
            opacity: Math.max(0, root.growth * 2 - 1)

            Image {
                id: logo

                readonly property real shape: logo.implicitWidth / Math.max(1, logo.implicitHeight)

                anchors.horizontalCenter: parent.horizontalCenter
                width: Math.min(root.width * 0.44, Math.round(root.height * 0.3) * logo.shape)
                height: logo.shape > 0 ? logo.width / logo.shape : 0
                visible: logo.status === Image.Ready && logo.shape > 0
                source: root.entry?.logo ? `file://${root.entry.logo}` : ""
                sourceSize.width: root.width * 0.88
                layer.enabled: logo.visible
                layer.effect: MultiEffect {
                    shadowEnabled: true
                    shadowColor: Qt.alpha(Theme.palette.m3shadow, 0.7)
                    shadowBlur: 0.8
                    shadowVerticalOffset: Theme.metrics.focusStroke
                }
            }

            Text {
                anchors.horizontalCenter: parent.horizontalCenter
                width: parent.width
                visible: !logo.visible
                horizontalAlignment: Text.AlignHCenter
                text: root.entry?.title ?? ""
                textFormat: Text.PlainText
                color: ShellPalette.foreground
                elide: Text.ElideRight
                font.family: Theme.font.brand
                font.pixelSize: Theme.font.displayMediumSize
                font.weight: Theme.font.boldWeight
                font.letterSpacing: -1
            }

            Text {
                anchors.horizontalCenter: parent.horizontalCenter
                width: parent.width
                horizontalAlignment: Text.AlignHCenter
                wrapMode: Text.Wrap
                text: root.message
                textFormat: Text.PlainText
                color: root.failed ? Theme.palette.m3error : ShellPalette.foreground
                opacity: root.failed ? 1 : 0.8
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
                        required property var modelData
                        readonly property bool selected: Launcher.cardInput && root.choice === button.index

                        width: Theme.metrics.touchTarget * 3
                        height: Theme.metrics.primaryButtonHeight
                        radius: height / 2
                        color: button.selected ? ShellPalette.focus : Qt.alpha(ShellPalette.foreground, 0.16)
                        border.width: Theme.metrics.stroke
                        border.color: Qt.alpha(ShellPalette.foreground, 0.22)

                        Text {
                            anchors.centerIn: parent
                            text: button.modelData.text
                            color: button.selected ? Theme.palette.m3onPrimary : ShellPalette.foreground
                            font.family: Theme.font.plain
                            font.pixelSize: Theme.font.bodyLargeSize
                            font.weight: Theme.font.mediumWeight
                        }

                        TapHandler {
                            enabled: root.interactive
                            onTapped: button.modelData.activate()
                        }
                    }
                }
            }
        }
    }
}
