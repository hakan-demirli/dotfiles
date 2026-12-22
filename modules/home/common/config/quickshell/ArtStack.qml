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
    // The size of a picture at the moment that it comes in, as a part of its
    // size at rest. The picture comes to rest from there, around the given
    // point. The picture below it does not move.
    property real approach: 1
    property int approachDuration: root.duration
    property int approachOrigin: Item.Center
    // Each layer has a number, and a newer layer has a larger one: the number
    // of the newest layer, and the number and the picture of the layer in front.
    property int newest: 0
    property int front: 0
    property string frontPath: ""
    readonly property bool empty: root.frontPath.length === 0

    function push() {
        // A picture that did not come in before the next one is not wanted.
        while (layers.count > 0 && !layers.get(layers.count - 1).shown)
            layers.remove(layers.count - 1);
        if (layers.count > 0 && layers.get(layers.count - 1).path === root.source)
            return;
        root.newest += 1;
        layers.append({
            number: root.newest,
            path: root.source,
            shown: false
        });
        // No picture has nothing to load.
        if (root.source.length === 0)
            root.show(root.newest, false);
    }

    // The layer comes to the front when its picture has loaded. A picture
    // that does not load is no picture.
    function show(number, loaded) {
        const last = layers.count - 1;
        if (last < 0 || layers.get(last).number !== number || layers.get(last).shown)
            return;
        layers.setProperty(last, "shown", true);
        root.frontPath = loaded ? layers.get(last).path : "";
        root.front = number;
        prune.restart();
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
            while (layers.count > 0 && layers.get(0).number < root.front)
                layers.remove(0);
        }
    }

    Repeater {
        model: layers

        Image {
            id: layer

            required property int number
            required property string path
            required property bool shown

            anchors.fill: parent
            source: layer.path.length > 0 ? `file://${layer.path}` : ""
            sourceSize: root.sourceSize
            fillMode: root.fillMode
            horizontalAlignment: root.horizontalAlignment
            verticalAlignment: root.verticalAlignment
            asynchronous: true
            transformOrigin: root.approachOrigin
            // A layer below the front stays until the front covers it. Below
            // an empty front, it goes with the same fade.
            opacity: layer.shown && (layer.number === root.front || !root.empty) ? 1 : 0
            scale: layer.shown ? 1 : root.approach

            // A picture that the memory still has is there at once, before
            // this layer can fade. So the layer comes in a moment later.
            onStatusChanged: {
                if (layer.status === Image.Ready || layer.status === Image.Error)
                    Qt.callLater(root.show, layer.number, layer.status === Image.Ready);
            }

            Behavior on opacity {
                NumberAnimation {
                    duration: root.duration
                    easing.type: Easing.InOutQuad
                }
            }

            Behavior on scale {
                NumberAnimation {
                    duration: root.approachDuration
                    easing.type: Easing.OutCubic
                }
            }
        }
    }
}
