pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Bluetooth
import Quickshell.Services.Pipewire

Item {
    id: root

    readonly property var sink: Pipewire.defaultAudioSink
    readonly property var source: Pipewire.defaultAudioSource
    readonly property bool microphoneAvailable: root.source && root.source.audio
    readonly property bool microphoneMuted: !root.microphoneAvailable || root.source.audio.muted

    signal requestClose
    signal requestMenu(string menu)

    implicitWidth: Theme.metrics.menuWidth
    implicitHeight: content.implicitHeight + Theme.space.large * 2
    focus: true

    Keys.onEscapePressed: MenuTrail.back()

    PwObjectTracker {
        objects: [Pipewire.defaultAudioSink, Pipewire.defaultAudioSource]
    }

    SystemClock {
        id: clock

        precision: SystemClock.Minutes
    }

    ColumnLayout {
        id: content

        anchors.fill: parent
        anchors.margins: Theme.space.large
        spacing: Theme.space.small

        MenuHeader {
            Layout.fillWidth: true
            title: Qt.formatTime(clock.date, "HH:mm")
            onClose: root.requestClose()
            actions: [
                HeaderButton {
                    visible: AgentService.disks.length > 0
                    icon: "\ue8fb"
                    tooltip: "Disks"
                    onActivated: root.requestMenu("disks")
                },
                HeaderButton {
                    visible: TrayService.items.length > 0
                    icon: "\ue53b"
                    attention: TrayService.attention
                    tooltip: "Background apps"
                    onActivated: root.requestMenu("apps")
                },
                HeaderButton {
                    icon: NotificationService.doNotDisturb ? "\ue644" : "\ue7f4"
                    badge: NotificationService.unseen > 0 ? String(NotificationService.unseen) : ""
                    tooltip: NotificationService.unseen > 0 ? `${NotificationService.unseen} new notifications` : "Notifications"
                    onActivated: root.requestMenu("notifications")
                },
                HeaderButton {
                    icon: "\ue8ac"
                    tooltip: "Power"
                    onActivated: root.requestMenu("power")
                }
            ]
        }

        ControlTile {
            // A game that starts for the first time has no progress to lose.
            readonly property bool asks: Launcher.phase === Launcher.Phase.Running || Launcher.held

            Layout.fillWidth: true
            visible: SystemActions.consoleShell && Launcher.active
            navigates: asks
            icon: "\ue879"
            title: `${asks ? "Quit" : "Cancel"} ${Launcher.title}`
            subtitle: "Back to the home screen"
            onActivated: {
                if (asks) {
                    root.requestMenu("quit");
                    return;
                }
                root.requestClose();
                Launcher.quit();
            }
        }

        RowLayout {
            Layout.fillWidth: true
            spacing: Theme.space.small

            QuickToggle {
                Layout.fillWidth: true
                icon: "\ue644"
                checked: NotificationService.doNotDisturb
                tooltip: NotificationService.doNotDisturb ? "Do not disturb: on" : "Do not disturb: off"
                onActivated: NotificationService.toggleDoNotDisturb()
            }

            QuickToggle {
                Layout.fillWidth: true
                enabled: root.microphoneAvailable
                icon: root.microphoneMuted ? "\ue02b" : "\ue029"
                checked: !root.microphoneMuted
                tooltip: !root.microphoneAvailable ? "No microphone" : root.microphoneMuted ? "Microphone: muted" : "Microphone: on"
                onActivated: root.source.audio.muted = !root.source.audio.muted
            }

            QuickToggle {
                Layout.fillWidth: true
                visible: SystemActions.rotationLockAvailable
                icon: SystemActions.rotationLocked ? "\ue1c0" : "\ue1c1"
                checked: SystemActions.rotationLocked
                tooltip: SystemActions.rotationLocked ? "Rotation: locked" : "Rotation: auto"
                onActivated: SystemActions.toggleRotationLock()
            }

            QuickToggle {
                Layout.fillWidth: true
                icon: "\ue312"
                checked: KeyboardService.active
                tooltip: KeyboardService.active ? "On-screen keyboard: on" : "On-screen keyboard: off"
                onActivated: KeyboardService.toggle()
            }

            QuickToggle {
                Layout.fillWidth: true
                icon: "\ue541"
                checked: SystemActions.awake
                tooltip: SystemActions.awake ? "Stay awake: on" : "Stay awake: off"
                onActivated: SystemActions.toggleAwake()
            }

            QuickToggle {
                Layout.fillWidth: true
                icon: "\ue922"
                checked: DeadlineService.timelineVisible
                tooltip: DeadlineService.timelineVisible ? "Deadline timeline: on" : "Deadline timeline: off"
                onActivated: DeadlineService.toggleTimeline()
            }
        }

        GridLayout {
            Layout.fillWidth: true
            columns: Theme.metrics.menuColumns
            rowSpacing: Theme.space.small
            columnSpacing: Theme.space.small

            ControlTile {
                Layout.fillWidth: true
                icon: NetworkService.icon
                title: NetworkService.link === NetworkService.Link.Down ? "Network" : NetworkService.connectionName
                subtitle: TailscaleService.exitNode ? TailscaleService.status : NetworkService.status
                onActivated: root.requestMenu("network")
            }

            ControlTile {
                Layout.fillWidth: true
                icon: "\ue1a7"
                title: "Bluetooth"
                subtitle: Bluetooth.defaultAdapter && Bluetooth.defaultAdapter.enabled ? "On" : "Off"
                onActivated: root.requestMenu("bluetooth")
            }

            ControlTile {
                Layout.fillWidth: true
                icon: "\ue32d"
                title: "Audio"
                subtitle: {
                    const output = root.sink ? root.sink.description : "No output";
                    return root.microphoneAvailable && root.microphoneMuted ? `${output} - mic muted` : output;
                }
                onActivated: root.requestMenu("audio")
            }

            ControlTile {
                Layout.fillWidth: true
                icon: "\ue3ac"
                title: "Display"
                subtitle: SystemActions.refreshRate > 0 ? `${Math.max(BrightnessService.percent, 0)}% - ${SystemActions.refreshRate} Hz` : `${Math.max(BrightnessService.percent, 0)}%`
                onActivated: root.requestMenu("brightness")
            }

            ControlTile {
                Layout.fillWidth: true
                visible: BatteryService.available
                icon: BatteryService.charging ? "\ue1a3" : "\ue1a4"
                title: "Battery"
                subtitle: BatteryService.percentage >= 0 ? `${BatteryService.percentage}% - ${BatteryService.detail}` : "Unavailable"
                onActivated: root.requestMenu("battery")
            }

            ControlTile {
                Layout.fillWidth: true
                visible: SystemActions.deviceAvailable
                icon: "\ue429"
                title: "Device"
                subtitle: {
                    const profile = SystemActions.powerProfileAvailable ? SystemActions.powerProfile.charAt(0).toUpperCase() + SystemActions.powerProfile.slice(1) : "";
                    const limit = Launcher.game.length > 0 && HudService.covers(Launcher.item) ? HudService.limitOf(Launcher.game) : 0;
                    // The tile has room for two parts, so a frame limit takes the place of the temperature.
                    const temperature = SystemActions.temperature > 0 ? `${SystemActions.temperature} °C` : "";
                    return [profile, limit > 0 ? `${limit} FPS` : temperature].filter(part => part.length > 0).join(" - ") || "Controls";
                }
                onActivated: root.requestMenu("device")
            }

            ControlTile {
                Layout.fillWidth: true
                icon: SystemActions.recordingState === "recording" ? "\ue061" : "\ue04b"
                title: "Record"
                subtitle: SystemActions.recordingState
                onActivated: root.requestMenu("recording")
            }
        }
    }
}
