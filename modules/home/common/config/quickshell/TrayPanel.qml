pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import Quickshell

Item {
    id: root

    // The submenus that led here. Each level keeps the opener that owns the
    // entries of the next one, so a level closes only after the levels in it.
    property var levels: []
    readonly property var current: root.levels[root.levels.length - 1] ?? null
    readonly property var entries: (root.current ? root.current.opener : rootOpener).children.values
    // A new level puts its rows under a pointer that did not move, and a
    // second click must not press one of them.
    readonly property bool settling: settle.running

    signal requestClose

    implicitWidth: Theme.metrics.menuWidth
    implicitHeight: content.implicitHeight + Theme.space.large * 2
    focus: true

    Keys.onEscapePressed: root.back()

    function enter(entry: QsMenuEntry): void {
        const opener = openerComponent.createObject(root, {
            menu: entry
        });
        root.levels = [...root.levels,
            {
                opener: opener,
                title: entry.text
            }
        ];
        settle.restart();
        list.contentY = 0;
    }

    function back(): void {
        if (!root.current) {
            MenuTrail.back();
            return;
        }
        const closed = root.current;
        root.levels = root.levels.slice(0, -1);
        closed.opener.destroy();
        settle.restart();
        list.contentY = 0;
    }

    function choose(entry: QsMenuEntry): void {
        if (root.settling)
            return;
        if (entry.hasChildren) {
            root.enter(entry);
            return;
        }
        entry.triggered();
        root.requestClose();
    }

    Component.onDestruction: {
        for (const level of root.levels.slice().reverse())
            level.opener.destroy();
    }

    Connections {
        target: TrayService

        // The app can quit while its menu is open.
        function onSelectedChanged() {
            if (!TrayService.selected)
                MenuTrail.back();
        }
    }

    Timer {
        id: settle

        interval: Theme.duration.medium1
    }

    Component {
        id: openerComponent

        QsMenuOpener {}
    }

    QsMenuOpener {
        id: rootOpener

        menu: TrayService.selected?.menu ?? null
    }

    ColumnLayout {
        id: content

        anchors.fill: parent
        anchors.margins: Theme.space.large
        spacing: Theme.space.small

        MenuHeader {
            Layout.fillWidth: true
            title: root.current?.title ?? (TrayService.selected ? TrayService.label(TrayService.selected) : "")
            showBack: root.current !== null
            onBack: root.back()
            onClose: root.requestClose()
        }

        MenuList {
            id: list

            spacing: Theme.metrics.listSpacing

            Repeater {
                model: root.entries

                TrayMenuRow {
                    required property var modelData

                    width: parent?.width ?? 0
                    entry: modelData
                    onActivated: root.choose(entry)
                }
            }
        }
    }
}
