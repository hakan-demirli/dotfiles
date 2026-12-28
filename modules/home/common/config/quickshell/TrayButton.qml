import QtQuick
import Quickshell.Services.SystemTray

Rectangle {
    id: root

    required property SystemTrayItem item

    signal menuRequested
    signal launched

    implicitWidth: Theme.metrics.touchTarget
    implicitHeight: Theme.metrics.touchTarget
    radius: Theme.shape.large
    color: area.pressed ? Qt.alpha(ShellPalette.foreground, Theme.state.pressedOpacity) : area.containsMouse ? Qt.alpha(ShellPalette.foreground, Theme.state.hoverOpacity) : ShellPalette.surface
    border.width: Theme.metrics.stroke
    border.color: ShellPalette.indicator

    TrayIcon {
        anchors.centerIn: parent
        width: Theme.icon.medium
        height: Theme.icon.medium
        icon: root.item.icon
    }

    Rectangle {
        visible: root.item.status === Status.NeedsAttention
        anchors.top: parent.top
        anchors.right: parent.right
        anchors.margins: Theme.space.small
        width: Theme.space.small
        height: Theme.space.small
        radius: Theme.shape.full
        color: Theme.palette.m3error
    }

    ActionArea {
        id: area

        cornerRadius: root.radius
        acceptedButtons: Qt.LeftButton | Qt.RightButton | Qt.MiddleButton
        onClicked: mouse => {
            if (mouse.button === Qt.RightButton)
                root.menuRequested();
            else if (mouse.button === Qt.MiddleButton)
                root.item.secondaryActivate();
        }
        onActivated: {
            if (TrayService.opensMenu(root.item)) {
                root.menuRequested();
                return;
            }
            root.item.activate();
            root.launched();
        }
        onWheel: wheel => root.item.scroll(wheel.angleDelta.y || wheel.angleDelta.x, wheel.angleDelta.y === 0)
        Keys.onMenuPressed: root.menuRequested()
    }

    HoverTip {
        text: TrayService.detail(root.item)
        requested: area.containsMouse
        placement: "top"
    }
}
