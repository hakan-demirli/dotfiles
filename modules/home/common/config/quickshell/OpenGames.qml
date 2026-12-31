pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io

// The game that is open on each streaming host. It stays open when its stream
// ends without it, also when this device restarts.
Singleton {
    id: root

    readonly property string path: `${Quickshell.env("XDG_DATA_HOME") || Quickshell.env("HOME") + "/.local/share"}/game-library/open.json`
    // The id and the title of the game by the id of its host.
    property var games: ({})

    function has(item) {
        return !!item?.host && root.games[item.host]?.id === item.id;
    }

    // The title of the game that the host of an item has open in place of it.
    function other(item) {
        const open = root.games[item?.host ?? ""];
        return open && open.id !== item.id ? open.title : "";
    }

    function opened(item) {
        root.save(Object.assign({}, root.games, {
            [item.host]: {
                id: item.id,
                title: item.title
            }
        }));
    }

    function closed(host) {
        const games = Object.assign({}, root.games);
        delete games[host];
        root.save(games);
    }

    function save(games) {
        root.games = games;
        file.setText(`${JSON.stringify({
            games: games
        })}\n`);
    }

    FileView {
        id: file

        path: root.path
        printErrors: false
        onLoaded: {
            try {
                const games = {};
                const saved = JSON.parse(file.text()).games ?? {};
                for (const host in saved) {
                    const game = saved[host];
                    if (typeof game?.id === "string" && typeof game.title === "string")
                        games[host] = {
                            id: game.id,
                            title: game.title
                        };
                }
                // A game can start before the file is read.
                root.games = Object.assign(games, root.games);
            } catch (error) {}
        }
    }
}
