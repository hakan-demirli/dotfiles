pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import Quickshell.Widgets

// The home screen of a console: a bar of columns that crosses a list of games.
// The column and the game in front stay at one place, and the rest moves.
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

    property int column: 0
    // The game in front of every column, by the id of the column.
    property var rows: ({})
    property real dragX: 0
    property real dragY: 0
    property string dragAxis: ""
    property real columnPosition: root.column - (root.dragAxis === "x" ? root.dragX / root.columnStep : 0)

    readonly property real axisX: Math.round(root.width * 0.24)
    readonly property real axisY: Math.round(root.height * 0.27)
    readonly property real columnStep: Math.round(root.width * 0.14)
    readonly property real rowStep: Math.round(root.height * 0.105)
    readonly property real tileWidth: Math.round(root.height * 0.2)
    readonly property real tileHeight: Math.round(root.tileWidth * 9 / 16)
    readonly property real selectedY: root.axisY + Math.round(root.height * 0.17)
    readonly property real belowY: root.selectedY + Math.round(root.height * 0.14)
    readonly property real aboveY: root.axisY - Math.round(root.height * 0.12)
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

    // The place of a game on the screen: the games before the one in front are
    // above the bar of columns, and the others are below it.
    function centerY(offset) {
        if (offset <= -1)
            return root.aboveY + (offset + 1) * root.rowStep;
        if (offset < 0)
            return root.aboveY + (root.selectedY - root.aboveY) * (offset + 1);
        if (offset < 1)
            return root.selectedY + (root.belowY - root.selectedY) * offset;
        return root.belowY + (offset - 1) * root.rowStep;
    }

    function activate() {
        const column = root.current;
        const item = column?.items[root.rowOf(column)];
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
            duration: Theme.duration.short4
            easing.type: Easing.OutCubic
        }
    }

    Rectangle {
        anchors.fill: parent

        gradient: Gradient {
            GradientStop {
                position: 0
                color: Theme.palette.m3surfaceContainerLowest
            }

            GradientStop {
                position: 0.62
                color: Qt.darker(Theme.palette.m3primaryContainer, 1.5)
            }

            GradientStop {
                position: 1
                color: Theme.palette.m3surfaceDim
            }
        }
    }

    // The waves of the background. They do not move, so the screen costs
    // nothing while it shows the same picture.
    Canvas {
        anchors.fill: parent

        onPaint: {
            const context = getContext("2d");
            context.reset();
            const waves = [[0.52, 0.07, 1.1, 0.0, 0.1], [0.6, 0.09, 0.8, 1.7, 0.07], [0.7, 0.06, 1.4, 3.1, 0.05]];
            for (const [level, height, frequency, phase, alpha] of waves) {
                context.beginPath();
                context.moveTo(0, root.height);
                for (let x = 0; x <= root.width; x += 8)
                    context.lineTo(x, root.height * (level + height * Math.sin(frequency * x / root.width * Math.PI * 2 + phase)));
                context.lineTo(root.width, root.height);
                context.closePath();
                context.fillStyle = Qt.alpha(Theme.palette.m3primaryFixed, alpha);
                context.fill();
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
                    duration: Theme.duration.short4
                    easing.type: Easing.OutCubic
                }
            }

            Text {
                id: symbol

                x: -width / 2
                y: root.axisY - height / 2
                text: root.glyph(column.modelData.kind)
                color: ShellPalette.foreground
                opacity: 0.45 + 0.55 * column.nearness
                font.family: Theme.font.symbols
                font.pixelSize: Math.round(root.height * (0.075 + 0.03 * column.nearness))

                TapHandler {
                    onTapped: root.column = column.index
                }
            }

            Text {
                x: -width / 2
                y: root.axisY + symbol.height / 2
                text: column.modelData.title
                textFormat: Text.PlainText
                color: ShellPalette.foreground
                opacity: column.nearness
                font.family: Theme.font.plain
                font.pixelSize: Theme.font.labelMediumSize
                font.weight: Theme.font.mediumWeight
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
                        readonly property real size: 0.66 + 0.34 * row.nearness

                        y: root.centerY(row.offset)
                        visible: y > -root.tileHeight && y < root.height + root.tileHeight
                        opacity: 0.5 + 0.5 * row.nearness

                        Rectangle {
                            id: tile

                            x: -width / 2
                            y: -height / 2
                            width: root.tileWidth * row.size
                            height: root.tileHeight * row.size
                            radius: Theme.shape.small

                            gradient: Gradient {
                                GradientStop {
                                    position: 0
                                    color: Qt.darker(root.accent(column.modelData.kind), 1.5)
                                }

                                GradientStop {
                                    position: 1
                                    color: Qt.darker(root.accent(column.modelData.kind), 2.8)
                                }
                            }

                            Text {
                                anchors.centerIn: parent
                                visible: cover.status !== Image.Ready
                                text: row.modelData.icon ?? root.glyph(column.modelData.kind)
                                color: ShellPalette.foreground
                                font.family: Theme.font.symbols
                                font.pixelSize: Math.round(tile.height * 0.5)
                            }

                            // The cover of a game fills its tile.
                            ClippingRectangle {
                                anchors.fill: parent
                                radius: tile.radius
                                color: "transparent"
                                visible: cover.status === Image.Ready

                                Image {
                                    id: cover

                                    anchors.fill: parent
                                    source: row.modelData.art ? `file://${row.modelData.art}` : ""
                                    sourceSize.width: root.tileWidth * 2
                                    fillMode: Image.PreserveAspectCrop
                                    asynchronous: true
                                }
                            }
                        }

                        Column {
                            x: root.tileWidth / 2 + Theme.space.large
                            y: -height / 2
                            width: root.width - root.axisX - root.tileWidth / 2 - Theme.space.large * 3

                            Text {
                                width: parent.width
                                text: row.modelData.title
                                textFormat: Text.PlainText
                                color: ShellPalette.foreground
                                elide: Text.ElideRight
                                font.family: Theme.font.plain
                                font.pixelSize: Math.round(Theme.font.titleMediumSize + (Theme.font.headlineSmallSize - Theme.font.titleMediumSize) * row.nearness)
                                font.weight: Theme.font.mediumWeight
                            }

                            Text {
                                width: parent.width
                                visible: row.nearness > 0
                                opacity: row.nearness
                                text: row.modelData.detail ?? ""
                                textFormat: Text.PlainText
                                color: ShellPalette.foregroundMuted
                                elide: Text.ElideRight
                                font.family: Theme.font.plain
                                font.pixelSize: Theme.font.bodyMediumSize
                            }
                        }

                        Item {
                            x: -root.tileWidth / 2
                            y: -root.rowStep / 2
                            width: root.width - root.axisX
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
            font.pixelSize: Theme.icon.medium
        }

        Text {
            anchors.verticalCenter: parent.verticalCenter
            visible: BatteryService.available
            text: BatteryService.charging ? "\ue1a3" : "\ue1a4"
            color: ShellPalette.foreground
            font.family: Theme.font.symbols
            font.pixelSize: Theme.icon.medium
        }

        Text {
            anchors.verticalCenter: parent.verticalCenter
            visible: BatteryService.available
            text: `${BatteryService.percentage}%`
            color: ShellPalette.foreground
            font.family: Theme.font.plain
            font.pixelSize: Theme.font.titleMediumSize
        }

        Text {
            anchors.verticalCenter: parent.verticalCenter
            text: Qt.formatTime(clock.date, "HH:mm")
            color: ShellPalette.foreground
            font.family: Theme.font.plain
            font.pixelSize: Theme.font.titleLargeSize
        }
    }
}
