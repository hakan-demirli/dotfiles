pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts

Item {
    id: root

    signal requestClose
    signal requestMenu(string menu)

    implicitWidth: Theme.metrics.menuWidth
    implicitHeight: content.implicitHeight + Theme.space.large * 2
    focus: true

    Keys.onEscapePressed: MenuTrail.back()

    Connections {
        target: TrayService

        // The last app is gone, and so is the reason for this menu.
        function onItemsChanged() {
            if (TrayService.items.length === 0)
                MenuTrail.back();
        }
    }

    ColumnLayout {
        id: content

        anchors.fill: parent
        anchors.margins: Theme.space.large
        spacing: Theme.space.small

        MenuHeader {
            Layout.fillWidth: true
            title: "Background apps"
            onClose: root.requestClose()
        }

        MenuList {
            Repeater {
                model: TrayService.items

                AppRow {
                    required property var modelData

                    width: parent?.width ?? 0
                    item: modelData
                    onLaunched: root.requestClose()
                    onMenuRequested: {
                        TrayService.selected = item;
                        root.requestMenu("tray");
                    }
                }
            }
        }
    }
}
