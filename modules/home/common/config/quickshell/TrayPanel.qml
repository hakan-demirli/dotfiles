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
    implicitHeight: Math.min(header.implicitHeight + Theme.space.small + list.contentHeight + Theme.space.large * 2, Theme.metrics.panelExtraTallHeight)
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
        list.positionViewAtBeginning();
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
        list.positionViewAtBeginning();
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
        anchors.fill: parent
        anchors.margins: Theme.space.large
        spacing: Theme.space.small

        MenuHeader {
            id: header

            Layout.fillWidth: true
            title: root.current?.title ?? (TrayService.selected ? TrayService.label(TrayService.selected) : "")
            showBack: root.current !== null
            onBack: root.back()
            onClose: root.requestClose()
        }

        ListView {
            id: list

            Layout.fillWidth: true
            Layout.fillHeight: true
            keyNavigationEnabled: false
            clip: true
            spacing: Theme.metrics.listSpacing
            boundsBehavior: Flickable.StopAtBounds
            model: root.entries

            delegate: TrayMenuRow {
                required property var modelData

                width: ListView.view.width
                entry: modelData
                onActivated: root.choose(entry)
            }
        }
    }
}
