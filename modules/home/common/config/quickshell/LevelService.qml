pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Services.Pipewire

// Shows the volume, the microphone and the brightness for a moment when they
// change, whatever changed them: a key, an app or a device.
Singleton {
    id: root

    enum Kind {
        Output,
        Microphone,
        Brightness
    }

    readonly property var sink: Pipewire.defaultAudioSink
    readonly property var source: Pipewire.defaultAudioSource
    // The menu of the shell that is open.
    property string menu: ""

    property bool active: false
    property int kind: LevelService.Kind.Output

    readonly property real level: {
        switch (root.kind) {
        case LevelService.Kind.Output:
            return root.sink?.audio?.volume ?? 0;
        case LevelService.Kind.Microphone:
            return root.source?.audio?.volume ?? 0;
        default:
            return Math.max(BrightnessService.percent, 0) / 100;
        }
    }
    readonly property string icon: {
        switch (root.kind) {
        case LevelService.Kind.Output:
            if (root.sink?.audio?.muted ?? false)
                return "\ue04f";
            return root.level <= 0 ? "\ue04e" : root.level < 0.5 ? "\ue04d" : "\ue050";
        case LevelService.Kind.Microphone:
            return (root.source?.audio?.muted ?? false) ? "\ue02b" : "\ue029";
        default:
            return "\ue3ac";
        }
    }

    // The values that the popup knows. The first values of a device are not a
    // change, so a new default device shows no popup.
    property var outputNode: null
    property var outputState: null
    property var microphoneNode: null
    property var microphoneState: null
    property int brightness: -1

    // A node has no values before it is ready.
    function audioState(node) {
        if (!node || !node.ready || !node.audio || node.audio.volumes.length === 0)
            return null;
        return {
            volume: node.audio.volume,
            muted: node.audio.muted
        };
    }

    function outputMoved() {
        const state = root.audioState(root.sink);
        const previous = root.outputNode === root.sink ? root.outputState : null;
        root.outputNode = root.sink;
        root.outputState = state;
        if (previous && state && (previous.volume !== state.volume || previous.muted !== state.muted))
            root.show(LevelService.Kind.Output);
    }

    function microphoneMoved() {
        const state = root.audioState(root.source);
        const previous = root.microphoneNode === root.source ? root.microphoneState : null;
        root.microphoneNode = root.source;
        root.microphoneState = state;
        // Apps that record adjust the volume of the microphone all the time, so only the mute is a change.
        if (previous && state && previous.muted !== state.muted)
            root.show(LevelService.Kind.Microphone);
    }

    function brightnessMoved() {
        const previous = root.brightness;
        root.brightness = BrightnessService.percent;
        if (previous >= 0 && root.brightness >= 0 && previous !== root.brightness)
            root.show(LevelService.Kind.Brightness);
    }

    // A menu that has the control of a level shows that level itself.
    function covered(kind) {
        switch (kind) {
        case LevelService.Kind.Output:
            return root.menu === "audio";
        case LevelService.Kind.Microphone:
            return ["audio", "microphone", "control"].includes(root.menu);
        default:
            return root.menu === "brightness";
        }
    }

    function show(kind) {
        if (root.covered(kind))
            return;
        root.kind = kind;
        root.active = true;
        lifetime.restart();
    }

    onSinkChanged: root.outputMoved()
    onSourceChanged: root.microphoneMoved()
    Component.onCompleted: {
        root.outputMoved();
        root.microphoneMoved();
        root.brightnessMoved();
    }

    PwObjectTracker {
        objects: [root.sink, root.source]
    }

    Connections {
        target: root.sink

        function onReadyChanged() {
            root.outputMoved();
        }
    }

    Connections {
        target: root.sink?.audio ?? null

        function onVolumesChanged() {
            root.outputMoved();
        }

        function onMutedChanged() {
            root.outputMoved();
        }
    }

    Connections {
        target: root.source

        function onReadyChanged() {
            root.microphoneMoved();
        }
    }

    Connections {
        target: root.source?.audio ?? null

        function onVolumesChanged() {
            root.microphoneMoved();
        }

        function onMutedChanged() {
            root.microphoneMoved();
        }
    }

    Connections {
        target: BrightnessService

        function onPercentChanged() {
            root.brightnessMoved();
        }
    }

    Timer {
        id: lifetime

        interval: 1500
        onTriggered: root.active = false
    }
}
