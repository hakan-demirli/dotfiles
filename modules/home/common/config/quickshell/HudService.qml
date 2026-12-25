pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io

// The frame limit of each PC game and the overlay of all of them. A PC game
// starts through MangoHud, which reads both from one file. This service writes
// the file for the game in front, and MangoHud reads it again when it changes.
Singleton {
    id: root

    readonly property string directory: `${Quickshell.env("XDG_DATA_HOME") || Quickshell.env("HOME") + "/.local/share"}/game-library`
    readonly property string configPath: `${root.directory}/mangohud.conf`
    // "off", "fps" or "full".
    property string overlay: "off"
    // The frames a second of each game by its id. A game that is not in it has no limit.
    property var limits: ({})
    // The game that MangoHud draws in.
    property string game: ""

    function limitOf(id) {
        return root.limits[id] ?? 0;
    }

    // A game that starts gets its own limit.
    function prepare(id) {
        root.game = id;
        root.writeConfig();
    }

    function setLimit(id, frames) {
        const limits = Object.assign({}, root.limits);
        if (frames > 0)
            limits[id] = frames;
        else
            delete limits[id];
        root.limits = limits;
        root.save();
        if (id === root.game)
            root.writeConfig();
    }

    function setOverlay(overlay) {
        root.overlay = overlay;
        root.save();
        root.writeConfig();
    }

    function config() {
        const lines = [`fps_limit=${root.limitOf(root.game)}`];
        switch (root.overlay) {
        case "fps":
            lines.push("fps_only");
            break;
        case "full":
            lines.push("fps", "frametime", "frame_timing", "cpu_stats", "cpu_temp", "gpu_stats", "gpu_temp", "ram", "battery", "battery_watt");
            break;
        default:
            lines.push("no_display");
        }
        return `${lines.join("\n")}\n`;
    }

    function writeConfig() {
        configFile.setText(root.config());
    }

    function save() {
        stateFile.setText(`${JSON.stringify({
            overlay: root.overlay,
            limits: root.limits
        })}\n`);
    }

    FileView {
        id: stateFile

        path: `${root.directory}/hud.json`
        printErrors: false
        // A game can start before the file is read, so its file is written again then.
        onLoaded: {
            try {
                const state = JSON.parse(stateFile.text());
                if (["off", "fps", "full"].includes(state.overlay))
                    root.overlay = state.overlay;
                const limits = {};
                for (const id in state.limits ?? {}) {
                    const frames = state.limits[id];
                    if (Number.isInteger(frames) && frames > 0)
                        limits[id] = frames;
                }
                root.limits = limits;
            } catch (error) {}
            if (root.game.length > 0)
                root.writeConfig();
        }
    }

    FileView {
        id: configFile

        path: root.configPath
        printErrors: false
    }
}
