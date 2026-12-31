pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Effects
import Quickshell

// The home screen of a console: a bar of columns that crosses a list of games.
// The column and the game in front stay at one place, and the rest moves. The
// game in front has the whole screen: its wide picture comes out of its own
// light at the right, and its logo stands next to its cover.
Item {
    id: root

    signal menuRequested(string menu, int input)

    readonly property var settings: ({
            id: "settings",
            title: "Settings",
            kind: "settings",
            items: [
                {
                    title: "Network",
                    detail: "Wi-Fi and wired connections",
                    icon: "\ue63e",
                    menu: "network"
                },
                {
                    title: "Bluetooth",
                    detail: "Controllers and headphones",
                    icon: "\ue1a7",
                    menu: "bluetooth"
                },
                {
                    title: "Audio",
                    detail: "Volume and outputs",
                    icon: "\ue32d",
                    menu: "audio"
                },
                {
                    title: "Display",
                    detail: "Brightness and refresh rate",
                    icon: "\ue3ac",
                    menu: "brightness"
                },
                {
                    title: "Battery",
                    detail: "Charge and health",
                    icon: "\ue1a4",
                    menu: "battery"
                },
                {
                    title: "Device",
                    detail: "Performance, controls and lights",
                    icon: "\ue429",
                    menu: "device"
                },
                {
                    title: "Refresh library",
                    detail: "Look for new games",
                    icon: "\ue5d5",
                    refresh: true
                },
                {
                    title: "Power",
                    detail: "Sleep, restart and power off",
                    icon: "\ue8ac",
                    menu: "power"
                }
            ]
        })
    // The games that the user played last, from all the columns, the last
    // one first. A game there keeps the kind of its own column.
    readonly property var recent: {
        const entries = {};
        for (const column of Library.columns) {
            for (const entry of column.items)
                entries[entry.id] = Object.assign({
                    kind: column.kind
                }, entry);
        }
        return {
            id: "recent",
            title: "Recent",
            kind: "recent",
            empty: "No games played yet",
            items: Recent.games.map(id => entries[id]).filter(entry => entry !== undefined).slice(0, root.recentCount)
        };
    }
    // The user sees all the games of the column without a move of the list.
    readonly property int recentCount: 3
    // The columns have fixed places: a column that can be empty for a short
    // time is there when it is empty.
    readonly property var columns: [root.recent, ...Library.columns.filter(column => column.items.length > 0 || column.kind === "games"), root.settings]
    readonly property var current: root.columns[root.column] ?? null
    // The entry in front of the column in front.
    readonly property var entry: root.current?.items[root.rowOf(root.current)] ?? null
    readonly property string kind: root.entry?.kind ?? root.current?.kind ?? ""
    // The entries that some keys can bring to the front: the games before and
    // after the game in front, and the game in front of the columns at the left
    // and at the right. Their pictures are held ready while the home screen has
    // the input, so they come in without a load. The nearest entry is first.
    readonly property var near: {
        const entries = [];
        if (!root.enabled || !root.current)
            return entries;
        const row = root.rowOf(root.current);
        for (let step = 1; step <= root.pictureReach; step++) {
            for (const entry of [root.current.items[row + step], root.current.items[row - step]]) {
                if (entry)
                    entries.push(entry);
            }
        }
        for (const step of [1, -1]) {
            const column = root.columns[root.column + step];
            const entry = column?.items[root.rowOf(column)];
            if (entry)
                entries.push(entry);
        }
        return entries;
    }
    // A game has its wide picture ready when it is this many games from the
    // front, and its logo, which is small, one game earlier.
    readonly property int pictureReach: 3
    readonly property int logoReach: root.pictureReach + 1
    // The colour of the cover of each entry, by the id of the entry. An entry
    // has its colour from the time that it is in the library, so the colour is
    // there at once when the entry comes to the front.
    property var tints: ({})
    property color tint: {
        if (!root.entry)
            return Theme.palette.m3primary;
        return root.tints[root.entry.id] ?? root.tone(root.entry, root.kind);
    }

    property int column: 0
    // False until the home screen has the column of the start of the session.
    property bool placed: false
    // The game in front of every column, by the id of the column.
    property var rows: ({})
    property real dragX: 0
    property real dragY: 0
    property string dragAxis: ""
    // True from a move of the user until the list is still again.
    property bool moving: false
    property real columnPosition: root.column - (root.dragAxis === "x" ? root.dragX / root.columnStep : 0)

    readonly property real axisX: Math.round(root.width * 0.125)
    readonly property real axisY: Math.round(root.height * 0.125)
    readonly property real columnStep: Math.round(root.width * 0.1)
    readonly property real rowStep: Math.round(root.height * 0.094)
    readonly property real tileWidth: Math.round(root.height * 0.326)
    readonly property real tileHeight: Math.round(root.tileWidth * 215 / 460)
    // The size of a cover that is not in front, as a part of the cover in front.
    readonly property real smallSize: 0.5
    readonly property real selectedY: Math.round(root.height * 0.5)
    // The game in front has room above and below it for its logo.
    readonly property real gap: Math.round(root.height * 0.2)
    readonly property real infoX: root.axisX + root.tileWidth / 2 + Theme.space.extraLarge
    readonly property rect selectedTile: Qt.rect(root.axisX - root.tileWidth / 2, root.selectedY - root.tileHeight / 2, root.tileWidth, root.tileHeight)

    function glyph(kind) {
        switch (kind) {
        case "recent":
            return "\ue889";
        case "games":
            return "\uea28";
        case "host":
            return "\ue30a";
        case "system":
            return "\ue338";
        case "programs":
            return "\ue5c3";
        default:
            return "\ue8b8";
        }
    }

    function accent(kind) {
        switch (kind) {
        case "games":
            return Theme.palette.m3primary;
        case "host":
            return Theme.palette.m3tertiary;
        case "system":
            return Theme.palette.m3secondary;
        case "programs":
            return Theme.palette.m3warning;
        default:
            return Theme.palette.m3outline;
        }
    }

    // The first letters of the title of a game, for a cover without a picture.
    function monogram(title, kind) {
        if (kind !== "games" && kind !== "system")
            return "";
        const letters = [];
        for (const word of title.split(/\s+/)) {
            const first = word[0] ?? "";
            if (/^\d+$/.test(word))
                letters.push(word);
            else if (first === first.toUpperCase() && !/^[!-\/:-@\[-`{-~]/.test(first))
                letters.push(first);
        }
        return letters.slice(0, 3).join("");
    }

    // The colour of an entry without a picture: a game has a colour of its
    // own, which comes from its title, and every other entry has the colour of
    // its column.
    function tone(entry, kind) {
        if (root.monogram(entry.title, kind).length === 0)
            return root.accent(kind);
        let hue = 0;
        for (let index = 0; index < entry.title.length; index++)
            hue = (hue * 31 + entry.title.charCodeAt(index)) % 360;
        return Qt.hsla(hue / 360, 0.62, 0.66, 1);
    }

    function verb(entry, kind) {
        if (entry.menu || entry.refresh)
            return "Open";
        if (OpenGames.has(entry))
            return "Resume";
        return kind === "host" ? "Stream" : "Start";
    }

    function rowOf(column) {
        return Math.max(0, Math.min(column.items.length - 1, root.rows[column.id] ?? 0));
    }

    function setRow(column, row) {
        const rows = Object.assign({}, root.rows);
        rows[column.id] = Math.max(0, Math.min(column.items.length - 1, row));
        root.rows = rows;
    }

    // The session starts on the game that the user played last. Without
    // one, it starts on the games of the device.
    function place() {
        if (root.placed || !Library.loaded || !Recent.loaded)
            return;
        const games = root.columns.findIndex(column => column.kind === "games");
        root.column = root.recent.items.length > 0 || games < 0 ? 0 : games;
        root.placed = true;
    }

    function moveColumn(delta) {
        root.column = Math.max(0, Math.min(root.columns.length - 1, root.column + delta));
        root.moved();
    }

    function moveRow(delta) {
        if (root.current)
            root.setRow(root.current, root.rowOf(root.current) + delta);
        root.moved();
    }

    function moved() {
        root.moving = true;
        rest.restart();
    }

    function remark() {
        if (!root.entry || root.entry.art)
            return;
        mark.letters = root.monogram(root.entry.title, root.kind);
        mark.symbol = root.entry.icon ?? root.glyph(root.kind);
    }

    // The place of a game on the screen: the game in front has more room than
    // the games before and after it.
    function centerY(offset) {
        if (offset <= -1)
            return root.selectedY - root.gap + (offset + 1) * root.rowStep;
        if (offset < 1)
            return root.selectedY + root.gap * offset;
        return root.selectedY + root.gap + (offset - 1) * root.rowStep;
    }

    function activate(input) {
        const item = root.entry;
        if (!item)
            return;
        if (item.menu)
            root.menuRequested(item.menu, input);
        else if (item.refresh)
            Library.refresh();
        else
            Launcher.launch(item, root.selectedTile);
    }

    onColumnsChanged: {
        root.place();
        root.column = Math.max(0, Math.min(root.columns.length - 1, root.column));
    }
    onEntryChanged: root.remark()
    Component.onCompleted: {
        root.place();
        root.remark();
    }

    Connections {
        target: Library

        function onLoadedChanged() {
            root.place();
        }
    }

    Connections {
        target: Recent

        function onLoadedChanged() {
            root.place();
        }

        // The game that the user played last is in front of its column.
        function onGamesChanged() {
            root.setRow(root.recent, 0);
        }
    }

    Keys.onLeftPressed: root.moveColumn(-1)
    Keys.onRightPressed: root.moveColumn(1)
    Keys.onUpPressed: root.moveRow(-1)
    Keys.onDownPressed: root.moveRow(1)
    Keys.onReturnPressed: root.activate(MenuFocus.Input.Directional)
    Keys.onEnterPressed: root.activate(MenuFocus.Input.Directional)

    Behavior on columnPosition {
        enabled: root.placed && root.dragAxis !== "x"

        NumberAnimation {
            duration: Theme.duration.short2
            easing.type: Easing.OutCubic
        }
    }

    // The list is still when its move has ended.
    Timer {
        id: rest

        interval: Theme.duration.short2
        onTriggered: root.moving = false
    }

    Behavior on tint {
        ColorAnimation {
            duration: Theme.duration.short2
        }
    }

    Instantiator {
        model: Library.columns.reduce((entries, column) => entries.concat(column.items.filter(entry => entry.art)), [])

        ArtTint {
            id: coverTint

            required property var modelData

            cover: coverTint.modelData.art
            onValueChanged: coverTint.keep()
            onKnownChanged: coverTint.keep()

            function keep() {
                if (!coverTint.known)
                    return;
                const tints = Object.assign({}, root.tints);
                tints[coverTint.modelData.id] = coverTint.value;
                root.tints = tints;
            }
        }
    }

    // The screen draws nothing while it shows the same picture: the pictures
    // move only when the entry in front changes.
    Rectangle {
        anchors.fill: parent
        color: Theme.palette.m3scrim
    }

    AmbientLight {
        anchors.fill: parent
        source: root.entry?.hero ?? root.entry?.art ?? ""
        next: root.near.map(entry => entry.hero ?? entry.art ?? "").filter(path => path.length > 0)
        tone: root.tint
        brightness: -0.22
        opacity: 0.8
    }

    // An entry without a picture has its letters or its symbol there. They
    // are set in a small size and made large as a whole, and they change only
    // for an entry that shows them: a new text in a large size stops the
    // screen for a moment.
    Item {
        id: mark

        // The letters and the symbol of the last entry without a picture.
        property string letters: ""
        property string symbol: ""

        anchors.right: parent.right
        anchors.bottom: parent.bottom
        anchors.rightMargin: -Theme.space.large
        anchors.bottomMargin: -root.height * 0.1
        width: root.width * 0.5
        height: root.height * 0.78
        visible: opacity > 0
        opacity: hero.empty && root.entry && !root.entry.art ? 0.09 : 0

        Behavior on opacity {
            NumberAnimation {
                duration: Theme.duration.short2
            }
        }

        Text {
            anchors.right: parent.right
            anchors.bottom: parent.bottom
            visible: mark.letters.length > 0
            transformOrigin: Item.BottomRight
            scale: Math.min(mark.width / Math.max(1, implicitWidth), mark.height / Math.max(1, implicitHeight))
            text: mark.letters
            color: root.tint
            font.family: Theme.font.brand
            font.pixelSize: Theme.font.displayLargeSize
            font.weight: Font.Black
            font.letterSpacing: -Theme.metrics.stroke
        }

        Text {
            anchors.right: parent.right
            anchors.bottom: parent.bottom
            visible: mark.letters.length === 0
            transformOrigin: Item.BottomRight
            scale: Math.min(mark.width / Math.max(1, implicitWidth), mark.height / Math.max(1, implicitHeight))
            text: mark.symbol
            color: root.tint
            font.family: Theme.font.symbols
            font.pixelSize: Theme.font.displayLargeSize
        }
    }

    // The wide picture. Its left part goes into the light, below the list.
    Item {
        id: stage

        anchors.fill: parent
        layer.enabled: true
        layer.effect: MultiEffect {
            maskEnabled: true
            maskSource: fade
            maskThresholdMin: 0.5
            maskSpreadAtMin: 1
        }

        ArtStack {
            id: hero

            // The picture is wider than the screen. The screen shows the part right of its middle.
            width: Math.round(root.height * 1920 / 620)
            height: root.height
            x: (root.width - hero.width) * 0.64
            source: root.entry?.hero ?? ""
            next: root.near.map(entry => entry.hero ?? "").filter(path => path.length > 0)
            // A wide picture is large: the screen stands still for a moment
            // when the graphics memory takes one.
            resting: !root.moving && root.dragAxis.length === 0
            sourceSize.height: root.height * 2
        }
    }

    Item {
        id: fade

        anchors.fill: parent
        visible: false
        layer.enabled: true

        Rectangle {
            anchors.fill: parent

            gradient: Gradient {
                orientation: Gradient.Horizontal

                GradientStop {
                    position: 0.24
                    color: "transparent"
                }

                GradientStop {
                    position: 0.72
                    color: Theme.palette.m3scrim
                }
            }
        }
    }

    // The edges are dark below the text.
    Rectangle {
        anchors.fill: parent

        gradient: Gradient {
            orientation: Gradient.Horizontal

            GradientStop {
                position: 0
                color: Qt.alpha(Theme.palette.m3scrim, 0.6)
            }

            GradientStop {
                position: 0.62
                color: "transparent"
            }
        }
    }

    Rectangle {
        anchors.fill: parent

        gradient: Gradient {
            GradientStop {
                position: 0
                color: Qt.alpha(Theme.palette.m3scrim, 0.6)
            }

            GradientStop {
                position: 0.26
                color: "transparent"
            }

            GradientStop {
                position: 0.66
                color: "transparent"
            }

            GradientStop {
                position: 1
                color: Qt.alpha(Theme.palette.m3scrim, 0.72)
            }
        }
    }

    DragHandler {
        target: null
        onTranslationChanged: {
            if (root.dragAxis.length === 0) {
                if (Math.abs(translation.x) < Theme.space.medium && Math.abs(translation.y) < Theme.space.medium)
                    return;
                root.dragAxis = Math.abs(translation.x) > Math.abs(translation.y) ? "x" : "y";
            }
            if (root.dragAxis === "x")
                root.dragX = translation.x;
            else
                root.dragY = translation.y;
        }
        onActiveChanged: {
            if (active)
                return;
            const axis = root.dragAxis;
            root.dragAxis = "";
            if (axis === "x")
                root.moveColumn(-Math.round(root.dragX / root.columnStep));
            else if (axis === "y")
                root.moveRow(-Math.round(root.dragY / root.rowStep));
            root.dragX = 0;
            root.dragY = 0;
        }
    }

    Repeater {
        model: root.columns

        Item {
            id: column

            required property int index
            required property var modelData

            readonly property real offset: column.index - root.columnPosition
            readonly property real nearness: 1 - Math.min(1, Math.abs(column.offset))
            readonly property bool selected: column.index === root.column
            // One key brings this column to the front.
            readonly property bool close: Math.abs(column.index - root.column) <= 1
            property real rowPosition: root.rowOf(column.modelData) - (column.selected && root.dragAxis === "y" ? root.dragY / root.rowStep : 0)

            x: root.axisX + column.offset * root.columnStep

            Behavior on rowPosition {
                enabled: root.dragAxis !== "y"

                NumberAnimation {
                    duration: Theme.duration.short2
                    easing.type: Easing.OutCubic
                }
            }

            Text {
                id: symbol

                x: -width / 2
                y: root.axisY - height / 2
                text: root.glyph(column.modelData.kind)
                color: ShellPalette.foreground
                opacity: 0.38 + 0.62 * column.nearness
                font.family: Theme.font.symbols
                font.pixelSize: Math.round(root.height * (0.052 + 0.024 * column.nearness))

                TapHandler {
                    onTapped: root.column = column.index
                }
            }

            Text {
                x: -width / 2
                y: root.axisY + symbol.height / 2 - Theme.space.extraSmall / 2
                text: column.modelData.title
                textFormat: Text.PlainText
                color: ShellPalette.foreground
                opacity: column.nearness
                font.family: Theme.font.plain
                font.pixelSize: Theme.font.labelSmallSize
                font.weight: Theme.font.mediumWeight
                font.letterSpacing: 0.8
                font.capitalization: Font.AllUppercase
            }

            Item {
                opacity: Math.max(0, 1 - Math.abs(column.offset) * 2)
                visible: opacity > 0

                Text {
                    x: -root.tileWidth / 2
                    y: root.selectedY - height / 2
                    visible: column.modelData.items.length === 0
                    text: column.modelData.empty ?? "No games yet"
                    color: ShellPalette.foregroundMuted
                    font.family: Theme.font.plain
                    font.pixelSize: Theme.font.titleMediumSize
                }

                Repeater {
                    model: column.modelData.items

                    Item {
                        id: row

                        required property int index
                        required property var modelData

                        readonly property string kind: row.modelData.kind ?? column.modelData.kind
                        readonly property real offset: row.index - column.rowPosition
                        readonly property real nearness: 1 - Math.min(1, Math.abs(row.offset))
                        readonly property real size: root.smallSize + (1 - root.smallSize) * row.nearness
                        // Some keys bring this game to the front, so its logo is ready.
                        readonly property bool reachable: column.close && Math.abs(row.index - root.rowOf(column.modelData)) <= root.logoReach
                        // The logo of a game is its title. The screen never shows the
                        // letters of the title in the place of a logo that still loads.
                        readonly property bool branded: (row.modelData.logo ?? "").length > 0 && logo.status !== Image.Error

                        y: root.centerY(row.offset)
                        visible: opacity > 0 && y < root.height + root.tileHeight
                        // Only one game shows above the game in front.
                        opacity: Math.max(0, Math.min(1, 2 + row.offset))

                        // The cover in front lights the screen around it.
                        RectangularShadow {
                            anchors.fill: cover
                            visible: row.nearness > 0
                            opacity: row.nearness
                            radius: cover.radius
                            blur: Theme.space.extraLargeIncreased
                            spread: Theme.metrics.focusStroke
                            color: Qt.alpha(root.tint, 0.5)
                        }

                        GameCover {
                            id: cover

                            x: -width / 2
                            y: -height / 2
                            width: root.tileWidth * row.size
                            height: root.tileHeight * row.size
                            radius: Theme.shape.small + Theme.metrics.focusStroke * row.nearness
                            opacity: 0.7 + 0.3 * row.nearness
                            entry: row.modelData
                            glyph: root.glyph(row.kind)
                            tone: root.tone(row.modelData, row.kind)
                            monogram: root.monogram(row.modelData.title, row.kind)
                            resolution: root.tileWidth
                        }

                        // The ring of the game in front.
                        Rectangle {
                            anchors.fill: cover
                            anchors.margins: -Theme.metrics.focusStroke * 2
                            visible: row.nearness > 0
                            opacity: row.nearness
                            radius: cover.radius + Theme.metrics.focusStroke * 2
                            color: "transparent"
                            border.width: Theme.metrics.focusStroke
                            border.color: Qt.alpha(ShellPalette.foreground, 0.92)
                        }

                        // The title of a game that is not in front.
                        Text {
                            x: root.tileWidth * root.smallSize / 2 + Theme.space.large
                            y: -height / 2
                            width: root.width * 0.3
                            visible: opacity > 0
                            opacity: (1 - row.nearness) * 0.72
                            text: row.modelData.title
                            textFormat: Text.PlainText
                            color: ShellPalette.foreground
                            elide: Text.ElideRight
                            font.family: Theme.font.plain
                            font.pixelSize: Theme.font.titleSmallSize
                            font.weight: Theme.font.mediumWeight
                        }

                        // The logo of the game in front, or its title in large letters.
                        Column {
                            x: root.infoX - root.axisX + Theme.space.large * (1 - row.nearness)
                            y: -height / 2
                            width: root.width * 0.36
                            visible: row.nearness > 0
                            opacity: Math.max(0, row.nearness * 2 - 1)
                            spacing: Theme.space.medium

                            Image {
                                id: logo

                                readonly property real shape: logo.implicitWidth / Math.max(1, logo.implicitHeight)
                                readonly property bool shown: logo.status === Image.Ready && logo.shape > 0

                                // A wide logo has the width of its place, and a high logo the height.
                                width: Math.min(parent.width, Math.round(root.height * 0.21) * logo.shape)
                                height: logo.shape > 0 ? logo.width / logo.shape : 0
                                visible: logo.shown
                                source: row.modelData.logo && row.reachable ? `file://${row.modelData.logo}` : ""
                                sourceSize.width: parent.width * 2
                                asynchronous: true
                                layer.enabled: logo.shown
                                layer.effect: MultiEffect {
                                    shadowEnabled: true
                                    shadowColor: Qt.alpha(Theme.palette.m3shadow, 0.7)
                                    shadowBlur: 0.7
                                    shadowVerticalOffset: Theme.metrics.focusStroke
                                }
                            }

                            Text {
                                width: parent.width
                                visible: !row.branded
                                text: row.modelData.title
                                textFormat: Text.PlainText
                                color: ShellPalette.foreground
                                wrapMode: Text.Wrap
                                maximumLineCount: 2
                                elide: Text.ElideRight
                                lineHeight: 0.92
                                font.family: Theme.font.brand
                                font.pixelSize: Theme.font.displaySmallSize
                                font.weight: Theme.font.boldWeight
                                font.letterSpacing: -0.8
                            }

                            Row {
                                spacing: Theme.space.small

                                Rectangle {
                                    anchors.verticalCenter: parent.verticalCenter
                                    width: chip.width + Theme.space.medium * 2
                                    height: Theme.font.labelLargeLine + Theme.space.extraSmall
                                    radius: height / 2
                                    color: Qt.alpha(root.tint, 0.2)
                                    border.width: Theme.metrics.stroke
                                    border.color: Qt.alpha(root.tint, 0.5)

                                    Row {
                                        id: chip

                                        anchors.centerIn: parent
                                        spacing: Theme.space.extraSmall + Theme.metrics.focusStroke

                                        Text {
                                            anchors.verticalCenter: parent.verticalCenter
                                            text: root.glyph(row.kind)
                                            color: Qt.lighter(root.tint, 1.25)
                                            font.family: Theme.font.symbols
                                            font.pixelSize: Theme.icon.compact
                                        }

                                        Text {
                                            anchors.verticalCenter: parent.verticalCenter
                                            text: OpenGames.has(row.modelData) ? `Open on ${row.modelData.host}` : row.modelData.detail ?? ""
                                            textFormat: Text.PlainText
                                            color: ShellPalette.foreground
                                            font.family: Theme.font.plain
                                            font.pixelSize: Theme.font.labelMediumSize
                                            font.weight: Theme.font.mediumWeight
                                        }
                                    }
                                }

                                // The logo has no letters that all can read, so the title is there too.
                                Text {
                                    anchors.verticalCenter: parent.verticalCenter
                                    visible: row.branded
                                    text: row.modelData.title
                                    textFormat: Text.PlainText
                                    color: ShellPalette.foregroundMuted
                                    font.family: Theme.font.plain
                                    font.pixelSize: Theme.font.bodyMediumSize
                                }
                            }
                        }

                        Item {
                            x: -root.tileWidth / 2
                            y: -root.rowStep / 2
                            width: root.width * 0.5
                            height: root.rowStep

                            TapHandler {
                                onTapped: {
                                    if (row.index === root.rowOf(column.modelData))
                                        root.activate(MenuFocus.Input.Pointer);
                                    else
                                        root.setRow(column.modelData, row.index);
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    SystemClock {
        id: clock

        precision: SystemClock.Minutes
    }

    Row {
        anchors.top: parent.top
        anchors.right: parent.right
        anchors.topMargin: Theme.space.large
        anchors.rightMargin: Theme.space.extraLarge
        spacing: Theme.space.medium

        Text {
            anchors.verticalCenter: parent.verticalCenter
            text: NetworkService.icon
            color: ShellPalette.foreground
            font.family: Theme.font.symbols
            font.pixelSize: Theme.icon.small
        }

        Row {
            anchors.verticalCenter: parent.verticalCenter
            visible: BatteryService.available
            spacing: Theme.metrics.focusStroke

            Text {
                anchors.verticalCenter: parent.verticalCenter
                text: BatteryService.charging ? "\ue1a3" : "\ue1a4"
                color: ShellPalette.foreground
                font.family: Theme.font.symbols
                font.pixelSize: Theme.icon.small
            }

            Text {
                anchors.verticalCenter: parent.verticalCenter
                text: `${BatteryService.percentage}%`
                color: ShellPalette.foreground
                font.family: Theme.font.plain
                font.pixelSize: Theme.font.labelLargeSize
                font.weight: Theme.font.mediumWeight
            }
        }

        Text {
            anchors.verticalCenter: parent.verticalCenter
            text: Qt.formatTime(clock.date, "HH:mm")
            color: ShellPalette.foreground
            font.family: Theme.font.plain
            font.pixelSize: Theme.font.titleMediumSize
            font.weight: Theme.font.mediumWeight
        }
    }

    // The button that starts the entry in front: the lower one of the four
    // buttons at the right of the device.
    Row {
        anchors.right: parent.right
        anchors.bottom: parent.bottom
        anchors.rightMargin: Theme.space.extraLarge
        anchors.bottomMargin: Theme.space.largeIncreased
        spacing: Theme.space.small
        visible: root.entry !== null

        Item {
            id: buttons

            anchors.verticalCenter: parent.verticalCenter
            width: Theme.icon.medium
            height: width

            Repeater {
                model: 4

                Rectangle {
                    id: button

                    required property int index
                    // The upper, the left, the right and the lower button.
                    readonly property real across: [0.5, 0, 1, 0.5][button.index]
                    readonly property real down: [0, 0.5, 0.5, 1][button.index]

                    x: (buttons.width - width) * button.across
                    y: (buttons.height - height) * button.down
                    width: Math.round(buttons.width * 0.3)
                    height: width
                    radius: width / 2
                    color: button.down === 1 ? ShellPalette.foreground : Qt.alpha(ShellPalette.foreground, Theme.opacity.inactive)
                }
            }
        }

        Text {
            anchors.verticalCenter: parent.verticalCenter
            text: root.entry ? root.verb(root.entry, root.kind) : ""
            color: ShellPalette.foreground
            font.family: Theme.font.plain
            font.pixelSize: Theme.font.labelLargeSize
            font.weight: Theme.font.mediumWeight
        }
    }
}
