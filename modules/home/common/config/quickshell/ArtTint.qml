import QtQuick
import Quickshell

// The colour of the entry in front: the most vivid colour of its cover, or
// the colour that the entry has without a cover. It changes with a fade.
QtObject {
    id: root

    property var entry: null
    property color fallback: Theme.palette.m3primary
    property color value: root.entry?.art ? root.vivid : root.fallback

    readonly property color vivid: {
        let best = null;
        let score = 0.2;
        for (const color of root.quantizer.colors) {
            const vivid = color.hsvSaturation * Math.min(1, color.hsvValue * 1.6);
            if (vivid > score) {
                score = vivid;
                best = color;
            }
        }
        // A cover without a colour gives a light that is almost white.
        return best ? Qt.hsla(best.hslHue, Math.max(0.7, best.hslSaturation), 0.68, 1) : Theme.palette.m3primaryFixed;
    }

    readonly property ColorQuantizer quantizer: ColorQuantizer {
        source: root.entry?.art ? `file://${root.entry.art}` : ""
        depth: 3
        rescaleSize: 48
    }

    Behavior on value {
        ColorAnimation {
            duration: Theme.duration.short2
        }
    }
}
