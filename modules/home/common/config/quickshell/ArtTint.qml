import QtQuick
import Quickshell

// The colour of a cover: its most vivid colour.
QtObject {
    id: root

    // The file of the cover.
    property string cover: ""
    // The colour is there a moment after the cover is.
    readonly property bool known: root.quantizer.colors.length > 0
    readonly property color value: {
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
        source: root.cover.length > 0 ? `file://${root.cover}` : ""
        depth: 3
        rescaleSize: 48
    }
}
