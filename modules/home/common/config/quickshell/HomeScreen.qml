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

    signal menuRequested(string menu)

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
    readonly property var columns: [...Library.columns.filter(column => column.items.length > 0 || column.kind === "games"), root.settings]
    readonly property var current: root.columns[root.column] ?? null
    // The entry in front of the column in front.
    readonly property var entry: root.current?.items[root.rowOf(root.current)] ?? null
    readonly property string kind: root.current?.kind ?? ""
    readonly property color tint: artTint.value

    property int column: 0
    // The game in front of every column, by the id of the column.
    property var rows: ({})
    property real dragX: 0
    property real dragY: 0
    property string dragAxis: ""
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

    function moveColumn(delta) {
        root.column = Math.max(0, Math.min(root.columns.length - 1, root.column + delta));
    }

    function moveRow(delta) {
        if (root.current)
            root.setRow(root.current, root.rowOf(root.current) + delta);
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

    function activate() {
        const item = root.entry;
        if (!item)
            return;
        if (item.menu)
            root.menuRequested(item.menu);
        else if (item.refresh)
            Library.refresh();
        else
            Launcher.launch(item, root.selectedTile);
    }

    onColumnsChanged: root.column = Math.max(0, Math.min(root.columns.length - 1, root.column))

    Keys.onLeftPressed: root.moveColumn(-1)
    Keys.onRightPressed: root.moveColumn(1)
    Keys.onUpPressed: root.moveRow(-1)
    Keys.onDownPressed: root.moveRow(1)
    Keys.onReturnPressed: root.activate()
    Keys.onEnterPressed: root.activate()

    Behavior on columnPosition {
        enabled: root.dragAxis !== "x"

        NumberAnimation {
            duration: Theme.duration.medium1
            easing.type: Easing.OutCubic
        }
    }

    ArtTint {
        id: artTint

        entry: root.entry
        fallback: root.entry ? root.tone(root.entry, root.kind) : Theme.palette.m3primary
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
        tone: root.tint
        brightness: -0.22
        opacity: 0.8
    }

    // An entry without a picture has its letters or its symbol there.
    Text {
        readonly property string letters: root.entry ? root.monogram(root.entry.title, root.kind) : ""

        anchors.right: parent.right
        anchors.bottom: parent.bottom
        anchors.rightMargin: -Theme.space.large
        anchors.bottomMargin: -root.height * 0.1
        width: root.width * 0.5
        height: root.height * 0.78
        visible: opacity > 0
        opacity: hero.empty && root.entry && !root.entry.art ? 0.09 : 0
        text: letters.length > 0 ? letters : root.entry?.icon ?? root.glyph(root.kind)
        color: root.tint
        horizontalAlignment: Text.AlignRight
        verticalAlignment: Text.AlignBottom
        fontSizeMode: Text.Fit
        font.family: letters.length > 0 ? Theme.font.brand : Theme.font.symbols
        font.pixelSize: Math.round(root.height * 0.78)
        font.weight: Font.Black
        font.letterSpacing: -root.height * 0.012

        Behavior on opacity {
            NumberAnimation {
                duration: Theme.duration.long1
            }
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

        Item {
            id: frame

            // The picture is wider than the screen. The screen shows the part right of its middle.
            width: Math.round(root.height * 1920 / 620)
            height: root.height
            x: (root.width - frame.width) * 0.64
            transformOrigin: Item.Right

            ArtStack {
                id: hero

                anchors.fill: parent
                source: root.entry?.hero ?? ""
                sourceSize.height: root.height * 2
                delay: Theme.duration.short4
                duration: Theme.duration.long3
                // A new picture comes a little closer, then it is still.
                onFrontChanged: settle.restart()
            }

            NumberAnimation {
                id: settle

                target: frame
                property: "scale"
                from: 1.045
                to: 1
                duration: Theme.duration.extraLong4
                easing.type: Easing.OutCubic
            }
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
            property real rowPosition: root.rowOf(column.modelData) - (column.selected && root.dragAxis === "y" ? root.dragY / root.rowStep : 0)

            x: root.axisX + column.offset * root.columnStep

            Behavior on rowPosition {
                enabled: root.dragAxis !== "y"

                NumberAnimation {
                    duration: Theme.duration.medium1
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
                    text: "No games yet"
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

                        readonly property real offset: row.index - column.rowPosition
                        readonly property real nearness: 1 - Math.min(1, Math.abs(row.offset))
                        readonly property real size: root.smallSize + (1 - root.smallSize) * row.nearness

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
                            glyph: root.glyph(column.modelData.kind)
                            tone: root.tone(row.modelData, column.modelData.kind)
                            monogram: root.monogram(row.modelData.title, column.modelData.kind)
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
                                source: row.modelData.logo && row.nearness > 0 ? `file://${row.modelData.logo}` : ""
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
                                visible: !logo.shown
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
                                            text: root.glyph(column.modelData.kind)
                                            color: Qt.lighter(root.tint, 1.25)
                                            font.family: Theme.font.symbols
                                            font.pixelSize: Theme.icon.compact
                                        }

                                        Text {
                                            anchors.verticalCenter: parent.verticalCenter
                                            text: row.modelData.detail ?? ""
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
                                    visible: logo.shown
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
                                        root.activate();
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
