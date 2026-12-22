import QtQuick
import Quickshell.Widgets

// The cover of a game. A game without a picture has a card in the colour of
// its title, and an entry with a symbol (a setting or an app) has a badge.
Item {
    id: root

    required property var entry
    required property string glyph
    // The colour of the cover when the entry has no picture.
    required property color tone
    // The file of the picture.
    property string picture: root.entry?.art ?? ""
    property real radius: Theme.shape.medium
    // The largest width that the cover has on the screen, for the size of the picture in memory.
    property real resolution: 240
    // The first letters of the title, for a game without a picture.
    property string monogram: ""
    readonly property bool pictured: image.status === Image.Ready
    readonly property bool badge: !root.pictured && (root.entry?.icon ?? "").length > 0

    ClippingRectangle {
        anchors.fill: parent
        radius: root.radius
        color: "transparent"

        Rectangle {
            anchors.fill: parent
            visible: !root.pictured

            gradient: Gradient {
                orientation: Gradient.Vertical

                GradientStop {
                    position: 0
                    color: root.badge ? Qt.alpha(root.tone, 0.34) : Qt.hsla(root.tone.hslHue, 0.55, 0.4, 1)
                }

                GradientStop {
                    position: 1
                    color: root.badge ? Qt.alpha(root.tone, 0.1) : Qt.hsla((root.tone.hslHue + 0.09) % 1, 0.7, 0.13, 1)
                }
            }
        }

        // A large symbol runs out of the card, like a print on a cover.
        Text {
            visible: !root.pictured
            x: parent.width - width * 0.74
            y: parent.height - height * 0.72
            text: root.entry?.icon ?? root.glyph
            color: Qt.alpha(ShellPalette.foreground, root.badge ? 0.07 : 0.13)
            font.family: Theme.font.symbols
            font.pixelSize: Math.round(root.height * 1.25)
        }

        Text {
            anchors.centerIn: parent
            visible: !root.pictured && root.monogram.length === 0
            text: root.entry?.icon ?? root.glyph
            color: ShellPalette.foreground
            font.family: Theme.font.symbols
            font.pixelSize: Math.round(root.height * 0.46)
        }

        Text {
            anchors.centerIn: parent
            visible: !root.pictured && root.monogram.length > 0
            text: root.monogram
            color: ShellPalette.foreground
            font.family: Theme.font.brand
            font.pixelSize: Math.round(root.height * 0.44)
            font.weight: Font.Black
            font.letterSpacing: -root.height * 0.012
        }

        Image {
            id: image

            anchors.fill: parent
            source: root.picture.length > 0 ? `file://${root.picture}` : ""
            sourceSize.width: root.resolution * 2
            fillMode: Image.PreserveAspectCrop
            asynchronous: true
            visible: root.pictured
        }

        // The light that falls on the upper edge of the cover.
        Rectangle {
            anchors.fill: parent

            gradient: Gradient {
                GradientStop {
                    position: 0
                    color: Qt.alpha(ShellPalette.foreground, 0.1)
                }

                GradientStop {
                    position: 0.4
                    color: "transparent"
                }
            }
        }
    }

    Rectangle {
        anchors.fill: parent
        radius: root.radius
        color: "transparent"
        border.width: Theme.metrics.stroke
        border.color: Qt.alpha(ShellPalette.foreground, 0.14)
    }
}
