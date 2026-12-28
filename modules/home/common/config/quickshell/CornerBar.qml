import QtQuick
import Quickshell
import Quickshell.Services.Pipewire

Item {
    id: root

    signal menuRequested(string menu)

    property int thickness: Theme.metrics.barThickness
    property int armLength: thickness * 4
    property int gap: Theme.space.extraSmall
    property int blockRadius: Theme.shape.medium
    readonly property int armRadius: blockRadius + gap

    readonly property var audioSink: Pipewire.defaultAudioSink
    readonly property bool audioAvailable: audioSink && audioSink.audio
    readonly property bool audioMuted: !audioAvailable || audioSink.audio.muted
    readonly property real audioVolume: audioSink && audioSink.audio ? audioSink.audio.volume : 0
    readonly property var audioProperties: audioSink ? audioSink.properties : ({})
    readonly property string audioIdentity: audioSink ? `${audioSink.name} ${audioSink.description} ${audioProperties["node.name"] || ""}` : ""
    readonly property bool audioBluetooth: audioProperties["device.api"] === "bluez5" || audioIdentity.includes("bluez_output")
    readonly property bool audioHeadphones: audioBluetooth || /headphones?|headsets?/i.test(audioIdentity)
    readonly property bool audioDisplay: /hdmi|displayport/i.test(audioIdentity)
    readonly property string audioIcon: audioHeadphones ? "\ue310" : audioDisplay ? "\ue333" : audioMuted ? "\ue04f" : audioVolume < 0.5 ? "\ue04d" : "\ue050"
    readonly property string audioTooltip: audioAvailable ? `${audioSink.description} - ${Math.round(audioVolume * 100)}%${audioMuted ? " muted" : ""}` : "No audio output"
    readonly property string networkTooltip: NetworkService.link === NetworkService.Link.Down ? NetworkService.status : `${NetworkService.connectionName}\n${NetworkService.status}${TailscaleService.exitNode ? `\n${TailscaleService.status}` : ""}`
    readonly property int brightnessPercent: BrightnessService.percent

    readonly property int blockSize: thickness - gap * 2
    readonly property int corner: armLength - thickness

    implicitWidth: armLength
    implicitHeight: armLength

    function adjustVolume(steps) {
        if (!audioAvailable)
            return;
        const next = Math.max(0, Math.min(1, audioVolume + steps * 0.05));
        audioSink.audio.volume = Math.round(next * 100) / 100;
    }

    PwObjectTracker {
        objects: [Pipewire.defaultAudioSink]
    }

    SystemClock {
        id: clock

        precision: SystemClock.Minutes
    }

    Rectangle {
        x: root.corner
        y: 0
        width: root.thickness
        height: root.armLength
        color: ShellPalette.background
        topLeftRadius: root.armRadius
        topRightRadius: root.armRadius
    }

    Rectangle {
        x: 0
        y: root.corner
        width: root.armLength
        height: root.thickness
        color: ShellPalette.background
        topLeftRadius: root.armRadius
        bottomLeftRadius: root.armRadius
    }

    BarBlock {
        x: root.corner + root.gap
        y: root.corner - root.thickness * 3 + root.gap
        width: root.blockSize
        height: root.blockSize
        radius: root.blockRadius
        icon: BatteryService.charging ? "\ue1a3" : "\ue1a4"
        active: BatteryService.percentage >= 0
        level: BatteryService.percentage >= 0 ? BatteryService.percentage / 100 : -1
        tooltip: BatteryService.percentage >= 0 ? `${BatteryService.percentage}%\n${BatteryService.detail}` : "Battery unavailable"
        onActivated: root.menuRequested("battery")
    }

    TimeBlock {
        x: root.corner - root.thickness * 3 + root.gap
        y: root.corner + root.gap
        width: root.thickness * 2 - root.gap * 2
        height: root.blockSize
        radius: root.blockRadius
        hours: Qt.formatTime(clock.date, "HH")
        minutes: Qt.formatTime(clock.date, "mm")
        tooltip: Qt.formatDate(clock.date, "ddd d MMM")
        onActivated: root.menuRequested("clock")
    }

    BarBlock {
        id: menuBlock

        x: root.corner + root.gap
        y: root.corner + root.gap
        width: root.blockSize
        height: root.blockSize
        radius: root.blockRadius
        icon: "\ue5c3"

        badgeIcon: NotificationService.doNotDisturb ? "\ue644" : NotificationService.unseen > 0 ? "\ue7f4" : TrayService.attention ? "\ue645" : ""
        active: true
        tooltip: NotificationService.doNotDisturb ? "Do not disturb" : NotificationService.unseen > 0 ? `${NotificationService.unseen} new notifications` : TrayService.attention ? "An app needs attention" : "Control centre"
        tooltipPlacement: "top"
        onActivated: root.menuRequested("control")
        onContextActivated: root.menuRequested("notifications")
    }

    BarBlock {
        id: soundBlock

        x: root.corner - root.thickness + root.gap
        y: root.corner + root.gap
        width: root.blockSize
        height: root.blockSize
        radius: root.blockRadius
        icon: root.audioIcon
        badgeIcon: root.audioBluetooth ? "\ue1a7" : ""
        active: root.audioAvailable && !root.audioMuted
        scrollEnabled: true
        level: root.audioAvailable ? Math.min(root.audioVolume, 1) : -1
        tooltip: root.audioTooltip
        tooltipPlacement: "top"
        onActivated: root.menuRequested("audio")
        onContextActivated: {
            if (root.audioAvailable)
                root.audioSink.audio.muted = !root.audioSink.audio.muted;
        }
        onScrolled: function (steps) {
            root.adjustVolume(steps);
        }
    }

    BarBlock {
        id: networkBlock

        x: root.corner + root.gap
        y: root.corner - root.thickness + root.gap
        width: root.blockSize
        height: root.blockSize
        radius: root.blockRadius
        icon: NetworkService.icon
        badgeIcon: NetworkService.badge || (TailscaleService.exitNodeOffline ? "\ue002" : TailscaleService.exitNode ? "\ue0da" : "")
        active: NetworkService.link !== NetworkService.Link.Down
        level: NetworkService.signalLevel
        tooltip: root.networkTooltip
        onActivated: root.menuRequested("network")
    }

    BarBlock {
        id: brightnessBlock

        x: root.corner + root.gap
        y: root.corner - root.thickness * 2 + root.gap
        width: root.blockSize
        height: root.blockSize
        radius: root.blockRadius
        icon: "\ue3ac"
        active: root.brightnessPercent > 0
        scrollEnabled: true
        level: root.brightnessPercent >= 0 ? root.brightnessPercent / 100 : -1
        tooltip: root.brightnessPercent >= 0 ? `${root.brightnessPercent}%` : "Brightness unavailable"
        onActivated: root.menuRequested("brightness")
        onScrolled: function (steps) {
            BrightnessService.adjust(steps);
        }
    }
}
