import QtQuick
import QtQuick.Layouts
import Quickshell.Services.SystemTray

Rectangle {
    id: root

    required property SystemTrayItem item

    signal menuRequested
    signal launched

    function open(): void {
        if (TrayService.opensMenu(root.item)) {
            root.openMenu();
            return;
        }
        root.item.activate();
        root.launched();
    }

    function openMenu(): void {
        if (root.item.hasMenu) {
            root.menuRequested();
            return;
        }
        const point = root.mapToGlobal(root.width / 2, root.height / 2);
        TrayService.drawMenu(root.item, Math.round(point.x), Math.round(point.y));
        root.launched();
    }

    implicitHeight: Theme.metrics.controlRowHeight
    radius: Theme.shape.large
    color: area.pressed ? Qt.alpha(ShellPalette.foreground, Theme.state.pressedOpacity) : area.containsMouse ? Qt.alpha(ShellPalette.foreground, Theme.state.hoverOpacity) : ShellPalette.surface
    border.width: Theme.metrics.stroke
    border.color: ShellPalette.indicator

    ActionArea {
        id: area

        cornerRadius: root.radius
        acceptedButtons: Qt.LeftButton | Qt.RightButton
        onActivated: root.open()
        onContextActivated: root.openMenu()
    }

    RowLayout {
        anchors.fill: parent
        anchors.leftMargin: Theme.space.medium
        anchors.rightMargin: Theme.space.extraSmall
        spacing: Theme.space.small

        TrayIcon {
            Layout.preferredWidth: Theme.icon.medium
            Layout.preferredHeight: Theme.icon.medium
            Layout.rightMargin: Theme.space.extraSmall
            icon: root.item.icon
        }

        ColumnLayout {
            Layout.fillWidth: true
            spacing: 0

            Text {
                Layout.fillWidth: true
                text: TrayService.label(root.item)
                textFormat: Text.PlainText
                color: ShellPalette.foreground
                elide: Text.ElideRight
                font.family: Theme.font.plain
                font.pixelSize: Theme.font.bodyLargeSize
            }

            Text {
                Layout.fillWidth: true
                visible: text.length > 0
                text: TrayService.detail(root.item)
                textFormat: Text.PlainText
                color: root.item.status === Status.NeedsAttention ? ShellPalette.foreground : ShellPalette.foregroundMuted
                elide: Text.ElideRight
                font.family: Theme.font.plain
                font.pixelSize: Theme.font.bodySmallSize
            }
        }

        MenuIconButton {
            implicitWidth: Theme.metrics.touchTarget
            implicitHeight: Theme.metrics.touchTarget
            icon: "\ue5d4"
            onActivated: root.openMenu()
        }

        MenuIconButton {
            visible: TrayService.closable(root.item)
            implicitWidth: Theme.metrics.touchTarget
            implicitHeight: Theme.metrics.touchTarget
            icon: "\ue5cd"
            onActivated: TrayService.quit(root.item)
        }
    }
}
