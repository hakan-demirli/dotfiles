pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io

// The games that the user played last on this device. The home screen shows
// them in a column of their own, and it starts there.
Singleton {
    id: root

    readonly property string path: `${Quickshell.env("XDG_DATA_HOME") || Quickshell.env("HOME") + "/.local/share"}/game-library/recent.json`
    // The ids of the games in the library, the game that the user played last first.
    property var games: []
    // True when the file gave its games, and when there is no file.
    property bool loaded: false
    // A game can leave the library, and the games before it take its place.
    // So the file keeps more games than the home screen shows.
    readonly property int limit: 12

    function played(id) {
        root.games = [id, ...root.games.filter(game => game !== id)].slice(0, root.limit);
        file.setText(`${JSON.stringify({
            games: root.games
        })}\n`);
    }

    FileView {
        id: file

        path: root.path
        printErrors: false
        onLoaded: {
            try {
                const games = JSON.parse(file.text()).games;
                if (Array.isArray(games))
                    root.games = games.filter(game => typeof game === "string");
            } catch (error) {}
            root.loaded = true;
        }
        onLoadFailed: root.loaded = true
    }
}
