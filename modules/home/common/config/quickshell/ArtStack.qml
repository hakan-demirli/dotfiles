pragma ComponentBehavior: Bound

import QtQuick

// A picture that changes with a fade. The new picture comes in above the old
// one when it has loaded, so the screen never shows a hole. Nothing moves when
// the picture stays the same.
Item {
    id: root

    // The file of the picture, or nothing for no picture.
    property string source: ""
    property size sourceSize
    property int fillMode: Image.PreserveAspectCrop
    property int horizontalAlignment: Image.AlignHCenter
    property int verticalAlignment: Image.AlignVCenter
    property int duration: Theme.duration.long1
    // The time that a picture must stay the wanted one before it loads, so a
    // fast move through a list loads only the picture where it stops.
    property int delay: 0
    // The newest layer that has loaded.
    property int front: -1
    readonly property bool empty: (layers.get(root.front)?.path ?? "").length === 0

    function push() {
        if (layers.count > 0 && layers.get(layers.count - 1).path === root.source)
            return;
        layers.append({
            path: root.source,
            ready: root.source.length === 0
        });
        root.raise();
    }

    function raise() {
        for (let index = layers.count - 1; index > root.front; index--) {
            if (layers.get(index).ready) {
                root.front = index;
                prune.restart();
                return;
            }
        }
    }

    onSourceChanged: root.delay > 0 ? wait.restart() : root.push()
    Component.onCompleted: root.push()

    ListModel {
        id: layers
    }

    Timer {
        id: wait

        interval: root.delay
        onTriggered: root.push()
    }

    // The layers below the one in front go when it covers them.
    Timer {
        id: prune

        interval: root.duration + Theme.duration.short2
        onTriggered: {
            while (root.front > 0) {
                layers.remove(0);
                root.front -= 1;
            }
        }
    }

    Repeater {
        model: layers

        Image {
            id: layer

            required property int index
            required property string path

            anchors.fill: parent
            source: layer.path.length > 0 ? `file://${layer.path}` : ""
            sourceSize: root.sourceSize
            fillMode: root.fillMode
            horizontalAlignment: root.horizontalAlignment
            verticalAlignment: root.verticalAlignment
            asynchronous: true
            // A layer below the front stays until the front covers it. Below
            // an empty front, it goes with the same fade.
            opacity: layer.index > root.front || root.empty && layer.index < root.front ? 0 : 1

            onStatusChanged: {
                if (layer.status === Image.Ready || layer.status === Image.Error) {
                    layers.setProperty(layer.index, "ready", true);
                    root.raise();
                }
            }

            Behavior on opacity {
                NumberAnimation {
                    duration: root.duration
                    easing.type: Easing.InOutQuad
                }
            }
        }
    }
}
