import QtQuick
import QtQuick.Effects

// The light of a picture without its shapes, for a background. An entry
// without a picture gives two lights in its colour. The light is drawn small
// and made large, so a wide blur costs almost nothing.
Item {
    id: root

    property string source: ""
    // The files of the pictures that can be wanted next.
    property var next: []
    property color tone: Theme.palette.m3primary
    // The part of the size of the screen that the light is drawn at.
    property int shrink: 8
    property real saturation: 0.3
    property real brightness: -0.1

    Item {
        id: light

        width: root.width / root.shrink
        height: root.height / root.shrink
        visible: false

        Rectangle {
            anchors.fill: parent
            color: Qt.darker(root.tone, 5)
        }

        Rectangle {
            x: parent.width * 0.42
            y: -parent.height * 0.5
            width: parent.width * 0.8
            height: width
            radius: width / 2
            color: Qt.alpha(root.tone, 0.5)
        }

        Rectangle {
            x: -parent.width * 0.25
            y: parent.height * 0.45
            width: parent.width * 0.6
            height: width
            radius: width / 2
            color: Qt.alpha(Qt.hsla((root.tone.hslHue + 0.12) % 1, 0.7, 0.5, 1), 0.4)
        }

        ArtStack {
            anchors.fill: parent
            source: root.source
            next: root.next
            sourceSize: Qt.size(light.width, light.height)
        }
    }

    MultiEffect {
        source: light
        width: light.width
        height: light.height
        scale: root.shrink
        transformOrigin: Item.TopLeft
        blurEnabled: true
        blur: 1
        blurMax: 32
        saturation: root.saturation
        brightness: root.brightness
    }
}
