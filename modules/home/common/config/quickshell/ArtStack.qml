pragma ComponentBehavior: Bound

import QtQuick

// A picture that changes with a short fade. The new picture comes in above
// the old one when it has loaded, so the screen never shows a hole. Nothing
// moves when the picture stays the same.
//
// A picture is on the screen at once only when the work for it is done before
// it is wanted. A picture needs two steps of work: it loads from its file into
// the memory, and it goes from there into the graphics memory the first time
// that the screen draws it. The first step runs beside the screen. The second
// step stops the screen for a moment when the picture is large. So this also
// holds the pictures that can be wanted next: they load at once, and they go
// into the graphics memory one after the other while the screen is at rest.
Item {
    id: root

    // The file of the picture, or nothing for no picture.
    property string source: ""
    // The files of the pictures that can be wanted next.
    property var next: []
    // False while the screen moves. The work that stops the screen for a
    // moment waits for the rest. A wanted picture that the graphics memory
    // does not have also comes in at the rest, and not in the move.
    property bool resting: true
    property size sourceSize
    property int fillMode: Image.PreserveAspectCrop
    property int horizontalAlignment: Image.AlignHCenter
    property int verticalAlignment: Image.AlignVCenter
    property int duration: Theme.duration.short2
    // Each layer has a number, and a newer layer has a larger one: the number
    // of the newest layer, and the number and the picture of the layer in front.
    property int newest: 0
    property int front: 0
    property string frontPath: ""
    readonly property bool empty: root.frontPath.length === 0

    function push() {
        if (layers.count > 0 && layers.get(layers.count - 1).path === root.source)
            return;
        // A picture that did not come in before the next one is not wanted.
        while (layers.count > 0 && !layers.get(layers.count - 1).shown)
            layers.remove(layers.count - 1);
        if (layers.count > 0 && layers.get(layers.count - 1).path === root.source)
            return;
        root.newest += 1;
        layers.append({
            number: root.newest,
            path: root.source,
            arrived: false,
            loaded: false,
            shown: false
        });
        // No picture has nothing to load.
        if (root.source.length === 0)
            root.arrive(root.newest, false);
        else if ((stack.itemAt(layers.count - 1) as Image)?.status !== Image.Ready)
            root.giveWay();
    }

    // The picture of the newest layer is in the memory, or it does not load.
    // A picture that does not load is no picture.
    function arrive(number, loaded) {
        const last = layers.count - 1;
        if (last < 0 || layers.get(last).number !== number || layers.get(last).shown)
            return;
        layers.setProperty(last, "arrived", true);
        layers.setProperty(last, "loaded", loaded);
        root.reveal();
    }

    // Brings the newest layer to the front.
    function reveal() {
        const last = layers.count - 1;
        if (last < 0 || !layers.get(last).arrived || layers.get(last).shown)
            return;
        const path = layers.get(last).path;
        const loaded = layers.get(last).loaded;
        if (loaded && !root.resting && !root.drawn(path))
            return;
        layers.setProperty(last, "shown", true);
        root.frontPath = loaded ? path : "";
        root.front = layers.get(last).number;
        prune.restart();
        root.prepare();
    }

    // The graphics memory has the picture: a spare drew it, or a layer shows it.
    function drawn(path) {
        for (let index = 0; index < spares.count; index++) {
            if (spares.get(index).path === path)
                return spares.get(index).drawn;
        }
        return root.onScreen(path);
    }

    function onScreen(path) {
        for (let index = 0; index < layers.count; index++) {
            if (layers.get(index).shown && layers.get(index).path === path)
                return true;
        }
        return false;
    }

    // The picture of a spare is in the memory, or it does not load.
    function loaded(index) {
        const status = (spareItems.itemAt(index) as Image)?.status;
        return status === Image.Ready || status === Image.Error;
    }

    // The pictures load one after the other, in an order that this cannot
    // choose. So the wanted picture loads alone: the spares that have not
    // loaded go, and they come back when the wanted picture is there.
    function giveWay() {
        for (let index = spares.count - 1; index >= 0; index--) {
            if (!root.loaded(index))
                spares.remove(index);
        }
    }

    // Holds the pictures that can be wanted next, and lets the others go. A
    // picture that stays is not loaded again.
    function prepare() {
        if (layers.count > 0 && !layers.get(layers.count - 1).shown)
            return;
        const held = [];
        for (let index = spares.count - 1; index >= 0; index--) {
            if (root.next.includes(spares.get(index).path))
                held.push(spares.get(index).path);
            else
                spares.remove(index);
        }
        for (const path of root.next) {
            if (held.includes(path))
                continue;
            held.push(path);
            spares.append({
                path: path,
                drawn: root.onScreen(path)
            });
        }
        root.schedule();
    }

    // Lets one spare that has loaded go into the graphics memory, and tells
    // if there was one.
    function draw() {
        for (let index = 0; index < spares.count; index++) {
            if (!spares.get(index).drawn && root.loaded(index)) {
                spares.setProperty(index, "drawn", true);
                return true;
            }
        }
        return false;
    }

    function schedule() {
        if (root.resting)
            pace.start();
    }

    onSourceChanged: root.push()
    onNextChanged: root.prepare()
    onRestingChanged: {
        if (!root.resting) {
            pace.stop();
            return;
        }
        root.reveal();
        root.schedule();
    }
    Component.onCompleted: root.push()

    ListModel {
        id: layers
    }

    ListModel {
        id: spares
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

    // One spare goes into the graphics memory at a time, so the screen can
    // answer a key between two of them.
    Timer {
        id: pace

        interval: Theme.duration.short1
        onTriggered: {
            if (root.draw())
                root.schedule();
        }
    }

    // A layer gets the picture of a spare at once, because both ask for the
    // same file in the same way. A spare draws one point of its picture, too
    // faint to see: that is enough for the graphics memory to take the picture.
    Repeater {
        id: spareItems

        model: spares

        Image {
            id: spare

            required property string path
            required property bool drawn

            width: 1
            height: 1
            opacity: 0.01
            visible: spare.drawn
            source: `file://${spare.path}`
            sourceSize: root.sourceSize
            fillMode: root.fillMode
            asynchronous: true

            onStatusChanged: {
                if (spare.status === Image.Ready || spare.status === Image.Error)
                    root.schedule();
            }
        }
    }

    Repeater {
        id: stack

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
            // A layer below the front stays until the front covers it. Below
            // an empty front, it goes with the same fade.
            opacity: layer.shown && (layer.number === root.front || !root.empty) ? 1 : 0

            // A picture that the memory still has is there at once, before
            // this layer can fade. So the layer comes in a moment later.
            onStatusChanged: {
                if (layer.status === Image.Ready || layer.status === Image.Error)
                    Qt.callLater(root.arrive, layer.number, layer.status === Image.Ready);
            }

            // Most of the fade is in its first part, so the picture is there fast.
            Behavior on opacity {
                NumberAnimation {
                    duration: root.duration
                    easing.type: Easing.OutCubic
                }
            }
        }
    }
}
