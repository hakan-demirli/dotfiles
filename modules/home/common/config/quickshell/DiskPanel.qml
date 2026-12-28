pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts

Item {
    id: root

    signal requestClose

    implicitWidth: Theme.metrics.menuWidth
    implicitHeight: content.implicitHeight + Theme.space.large * 2
    focus: true

    Keys.onEscapePressed: MenuTrail.back()

    function sizeText(bytes: real): string {
        const units = ["B", "kB", "MB", "GB", "TB"];
        let step = 0;
        let value = bytes;
        while (value >= 1000 && step < units.length - 1) {
            value /= 1000;
            step += 1;
        }
        return `${value >= 10 || step === 0 ? Math.round(value) : value.toFixed(1)} ${units[step]}`;
    }

    function open(disk: var): void {
        if (disk.mountPoint.length === 0) {
            AgentService.openDisk(disk.id);
            return;
        }
        SystemActions.run(["xdg-open", disk.mountPoint]);
        root.requestClose();
    }

    ColumnLayout {
        id: content

        anchors.fill: parent
        anchors.margins: Theme.space.large
        spacing: Theme.space.small

        MenuHeader {
            Layout.fillWidth: true
            title: "Disks"
            onClose: root.requestClose()
        }

        Text {
            Layout.fillWidth: true
            visible: AgentService.disks.length === 0
            text: "No disk is connected."
            color: ShellPalette.foregroundMuted
            horizontalAlignment: Text.AlignHCenter
            font.family: Theme.font.plain
            font.pixelSize: Theme.font.bodyMediumSize
        }

        MenuList {
            visible: AgentService.disks.length > 0

            Repeater {
                model: AgentService.disks

                Rectangle {
                    id: disk

                    required property var modelData

                    width: parent?.width ?? 0
                    implicitHeight: Theme.metrics.controlRowHeight
                    radius: Theme.shape.large
                    color: area.pressed ? Qt.alpha(ShellPalette.foreground, Theme.state.pressedOpacity) : area.containsMouse ? Qt.alpha(ShellPalette.foreground, Theme.state.hoverOpacity) : ShellPalette.surface
                    border.width: Theme.metrics.stroke
                    border.color: ShellPalette.indicator

                    ActionArea {
                        id: area

                        cornerRadius: disk.radius
                        onActivated: root.open(disk.modelData)
                    }

                    RowLayout {
                        anchors.fill: parent
                        anchors.leftMargin: Theme.space.medium
                        anchors.rightMargin: Theme.space.extraSmall
                        spacing: Theme.space.medium

                        Text {
                            text: disk.modelData.locked ? "\ue897" : "\ue1db"
                            color: ShellPalette.foreground
                            font.family: Theme.font.symbols
                            font.pixelSize: Theme.icon.medium
                        }

                        ColumnLayout {
                            Layout.fillWidth: true
                            spacing: 0

                            Text {
                                Layout.fillWidth: true
                                text: disk.modelData.name
                                textFormat: Text.PlainText
                                color: ShellPalette.foreground
                                elide: Text.ElideRight
                                font.family: Theme.font.plain
                                font.pixelSize: Theme.font.bodyLargeSize
                            }

                            Text {
                                Layout.fillWidth: true
                                text: `${root.sizeText(disk.modelData.size)} - ${disk.modelData.locked ? "Locked" : disk.modelData.mountPoint || "Not open"}`
                                textFormat: Text.PlainText
                                color: ShellPalette.foregroundMuted
                                elide: Text.ElideMiddle
                                font.family: Theme.font.plain
                                font.pixelSize: Theme.font.bodySmallSize
                            }
                        }

                        MenuIconButton {
                            implicitWidth: Theme.metrics.touchTarget
                            implicitHeight: Theme.metrics.touchTarget
                            icon: "\ue8fb"
                            onActivated: AgentService.ejectDisk(disk.modelData.id)
                        }
                    }
                }
            }
        }

        Text {
            Layout.fillWidth: true
            visible: AgentService.diskError.length > 0
            text: AgentService.diskError
            textFormat: Text.PlainText
            color: Theme.palette.m3error
            wrapMode: Text.Wrap
            font.family: Theme.font.plain
            font.pixelSize: Theme.font.bodySmallSize
        }
    }
}
