pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io

Singleton {
    id: root

    readonly property string path: `${Quickshell.env("XDG_DATA_HOME") || Quickshell.env("HOME") + "/.local/share"}/game-library/library.json`
    // The columns of the home screen, each with its games. A file that does not
    // parse keeps the columns that the home screen shows.
    property var columns: []
    // True when the file gave its columns, and when there is no file.
    property bool loaded: false

    function refresh() {
        SystemActions.run(["systemctl", "--user", "start", "--no-block", "game-library.service"]);
    }

    function read() {
        try {
            const columns = JSON.parse(file.text()).columns;
            if (Array.isArray(columns))
                root.columns = columns;
        } catch (error) {}
    }

    FileView {
        id: file

        path: root.path
        watchChanges: true
        printErrors: false
        onFileChanged: reload()
        onLoaded: {
            root.read();
            root.loaded = true;
        }
        onLoadFailed: root.loaded = true
    }
}
