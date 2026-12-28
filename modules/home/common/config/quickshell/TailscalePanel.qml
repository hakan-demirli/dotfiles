pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts

Item {
    id: root

    readonly property var choices: [
        {
            address: "",
            name: "None",
            detail: "Connect to the internet directly",
            online: true,
            selected: TailscaleService.exitNode === null
        },
        ...TailscaleService.exitNodes.map(node => Object.assign({
                detail: node.online ? node.address : "Offline"
            }, node))]

    signal requestClose

    implicitWidth: Theme.metrics.menuWidth
    implicitHeight: content.implicitHeight + Theme.space.large * 2
    focus: true

    Keys.onEscapePressed: MenuTrail.back()

    ColumnLayout {
        id: content

        anchors.fill: parent
        anchors.margins: Theme.space.large
        spacing: Theme.space.small

        MenuHeader {
            Layout.fillWidth: true
            title: "Tailscale"
            onClose: root.requestClose()
        }

        Text {
            Layout.fillWidth: true
            text: TailscaleService.exitNodeOffline ? "The exit node is offline, so there is no internet. Select another one or none." : "Exit node: the device that your internet traffic goes through"
            color: TailscaleService.exitNodeOffline ? Theme.palette.m3error : ShellPalette.foregroundMuted
            wrapMode: Text.Wrap
            font.family: Theme.font.plain
            font.pixelSize: Theme.font.bodySmallSize
        }

        MenuList {
            Repeater {
                model: root.choices

                Rectangle {
                    id: choice

                    required property var modelData

                    width: parent?.width ?? 0
                    implicitHeight: Theme.metrics.controlRowHeight
                    opacity: modelData.online ? 1 : Theme.opacity.muted
                    radius: Theme.shape.large
                    color: modelData.selected ? ShellPalette.indicator : area.pressed ? Qt.alpha(ShellPalette.foreground, Theme.state.pressedOpacity) : area.containsMouse ? Qt.alpha(ShellPalette.foreground, Theme.state.hoverOpacity) : "transparent"

                    RowLayout {
                        anchors.fill: parent
                        anchors.leftMargin: Theme.space.medium
                        anchors.rightMargin: Theme.space.medium
                        spacing: Theme.space.medium

                        Text {
                            text: choice.modelData.selected ? "\ue837" : "\ue836"
                            color: ShellPalette.foreground
                            font.family: Theme.font.symbols
                            font.pixelSize: Theme.icon.medium
                        }

                        ColumnLayout {
                            Layout.fillWidth: true
                            spacing: 0

                            Text {
                                Layout.fillWidth: true
                                text: choice.modelData.name
                                textFormat: Text.PlainText
                                color: ShellPalette.foreground
                                elide: Text.ElideRight
                                font.family: Theme.font.plain
                                font.pixelSize: Theme.font.bodyLargeSize
                            }

                            Text {
                                Layout.fillWidth: true
                                text: choice.modelData.detail
                                textFormat: Text.PlainText
                                color: ShellPalette.foregroundMuted
                                elide: Text.ElideRight
                                font.family: Theme.font.plain
                                font.pixelSize: Theme.font.bodySmallSize
                            }
                        }
                    }

                    ActionArea {
                        id: area

                        enabled: !TailscaleService.busy && choice.modelData.online && !choice.modelData.selected
                        cornerRadius: choice.radius
                        onActivated: TailscaleService.selectExitNode(choice.modelData.address)
                    }
                }
            }
        }

        RowLayout {
            Layout.fillWidth: true
            Layout.topMargin: Theme.space.small
            spacing: Theme.space.medium

            ColumnLayout {
                Layout.fillWidth: true
                spacing: 0

                Text {
                    text: "Local devices"
                    color: ShellPalette.foreground
                    font.family: Theme.font.plain
                    font.pixelSize: Theme.font.bodyLargeSize
                }

                Text {
                    Layout.fillWidth: true
                    text: "Reach printers and other devices nearby while an exit node is in use"
                    color: ShellPalette.foregroundMuted
                    wrapMode: Text.Wrap
                    font.family: Theme.font.plain
                    font.pixelSize: Theme.font.bodySmallSize
                }
            }

            ToggleSwitch {
                enabled: !TailscaleService.busy
                checked: TailscaleService.lanAccess
                onToggled: checked => TailscaleService.setLanAccess(checked)
            }
        }

        Text {
            Layout.fillWidth: true
            visible: TailscaleService.lastError.length > 0
            text: TailscaleService.lastError
            textFormat: Text.PlainText
            color: Theme.palette.m3error
            wrapMode: Text.Wrap
            font.family: Theme.font.plain
            font.pixelSize: Theme.font.bodySmallSize
        }
    }
}
