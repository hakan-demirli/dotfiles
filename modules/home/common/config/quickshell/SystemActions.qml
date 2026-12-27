pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Wayland

Singleton {
    id: root

    readonly property string home: Quickshell.env("HOME")

    property string recordingState: "idle"
    property string powerProfile: "unknown"
    property bool powerProfileAvailable: false
    property bool fanAvailable: false
    property int fanRpm: 0
    property int temperature: 0
    property var boardCommands: []
    // The clocks that the board caps: each with its frequencies in kHz, its cap and the cap of the profile.
    property var clockLimits: []
    property var queuedClockLimits: []
    readonly property bool clockLimitsCustom: clockLimits.some(clock => clock.limit !== clock.default)
    property string joystickLedColor: ""
    property int joystickLedBrightness: 0
    property var queuedJoystickLeds: []
    property var inputProfiles: []
    property string inputProfile: ""
    property bool inputProfilesInstalled: false
    // The game that a console started. It has the screen before its first window.
    property string frontGame: ""
    // The profile of the game or the app in front until the user selects one for it.
    property string frontControls: ""
    // The controls follow the game or the app in front, which keeps its own profile.
    readonly property string frontApp: frontGame.length > 0 ? frontGame : ToplevelManager.activeToplevel?.appId ?? ""
    // A console has a home screen in place of a desktop, and touch and gamepad input but no keyboard.
    readonly property bool consoleShell: Quickshell.env("QUICKSHELL_CONSOLE") === "1"
    property bool lowLatencyAvailable: false
    property bool lowLatency: false
    readonly property bool deviceAvailable: powerProfileAvailable || inputProfiles.length > 0 || boardCommands.includes("leds")
    property string refreshPolicy: "unknown"
    property int refreshRate: 0
    property int refreshMinRate: 0
    property int refreshMaxRate: 0
    property bool awake: false
    property bool rotationLockAvailable: false
    property bool rotationLocked: false
    property bool tabletLockAvailable: false
    property bool tabletLocked: false
    property bool canSuspend: true
    property bool canHibernate: false
    property bool polling: false
    property string queuedRecordingMode: ""

    function logindAllows(text) {
        const reply = parseJson(text);
        const answer = Array.isArray(reply.data) ? reply.data[0] : "";
        return answer === "yes" || answer === "challenge";
    }

    function parseJson(text) {
        try {
            return JSON.parse(text.trim());
        } catch (error) {
            return {};
        }
    }

    function run(command) {
        Quickshell.execDetached({
            command: ["systemd-run", "--user", "--scope", "--quiet", "--", ...command],
            environment: {
                QT_SCALE_FACTOR: null
            }
        });
    }

    function toggleRecording(mode) {
        run(["screen-record", "toggle", mode]);
    }

    function queueRecording(mode) {
        queuedRecordingMode = mode;
    }

    function runQueuedRecording() {
        const mode = queuedRecordingMode;
        queuedRecordingMode = "";
        if (mode)
            toggleRecording(mode);
    }

    function stopRecording() {
        run(["screen-record", "stop"]);
    }

    function setPowerProfile(profile) {
        run(["power-profile", profile]);
    }

    // A cap between two frequencies shows as the lower one.
    function clockStep(clock) {
        let step = 0;
        clock.frequencies.forEach((frequency, index) => {
            if (frequency <= clock.limit)
                step = index;
        });
        return step;
    }

    function formatFrequency(kilohertz) {
        return kilohertz >= 1000000 ? `${(kilohertz / 1000000).toFixed(2)} GHz` : `${Math.round(kilohertz / 1000)} MHz`;
    }

    function setClockLimit(name, kilohertz) {
        const current = clockLimits.find(clock => clock.name === name);
        if (!current || current.limit === kilohertz)
            return;
        clockLimits = clockLimits.map(clock => clock.name === name ? Object.assign({}, clock, {
                limit: kilohertz
            }) : clock);
        queueClockLimits([name, String(kilohertz)]);
    }

    function resetClockLimits() {
        clockLimits = clockLimits.map(clock => Object.assign({}, clock, {
                limit: clock.default
            }));
        queueClockLimits(["default"]);
    }

    // A new cap of a clock replaces its queued cap, and the default replaces all queued caps.
    function queueClockLimits(args) {
        queuedClockLimits = [...queuedClockLimits.filter(queued => args[0] !== "default" && queued[0] !== args[0]), args];
        if (!clockLimitsProcess.running)
            runQueuedClockLimits();
    }

    function runQueuedClockLimits() {
        const next = queuedClockLimits[0];
        if (!next) {
            powerStatus.refresh();
            return;
        }
        queuedClockLimits = queuedClockLimits.slice(1);
        clockLimitsProcess.command = ["power-profile", "clocks", ...next];
        clockLimitsProcess.running = true;
    }

    function setJoystickLeds(color) {
        if (color === "off")
            applyJoystickLeds(["off"]);
        else
            applyJoystickLeds([color, String(joystickLedBrightness > 0 ? joystickLedBrightness : 100)]);
    }

    function setJoystickLedBrightness(percent) {
        if (joystickLedColor.length > 0)
            applyJoystickLeds([joystickLedColor, String(percent)]);
    }

    function applyJoystickLeds(args) {
        if (args[0] !== "off")
            joystickLedColor = args[0];
        joystickLedBrightness = args[0] === "off" ? 0 : Number(args[1]);
        if (joystickLedsProcess.running) {
            queuedJoystickLeds = args;
            return;
        }
        joystickLedsProcess.command = ["power-profile", "leds", ...args];
        joystickLedsProcess.running = true;
    }

    function setInputProfile(profile) {
        inputProfile = profile;
        run(["input-profile", "set", ...(frontApp ? ["--app", frontApp] : []), profile]);
    }

    function reportFrontApp() {
        if (inputProfilesInstalled)
            run(["input-profile", "focus", ...(frontApp ? [...(frontControls ? ["--default", frontControls] : []), frontApp] : [])]);
    }

    onFrontAppChanged: Qt.callLater(root.reportFrontApp)
    onFrontControlsChanged: Qt.callLater(root.reportFrontApp)
    onInputProfilesInstalledChanged: Qt.callLater(root.reportFrontApp)

    function toggleLowLatency() {
        lowLatency = !lowLatency;
        run(["input-profile", "low-latency", lowLatency ? "on" : "off"]);
    }

    function setChargeLimit(limit) {
        chargeLimitProcess.command = ["power-profile", "charge-limit", limit];
        chargeLimitProcess.running = true;
    }

    function setRefreshPolicy(policy) {
        run(["auto_refresh", policy]);
        refreshSettle.restart();
    }

    function toggleAwake() {
        run([home + "/.local/bin/caffeinate-toggle.sh", "toggle"]);
    }

    function toggleRotationLock() {
        run([home + "/.local/bin/rotation-lock-toggle.sh", "toggle"]);
    }

    function toggleTabletLock() {
        run([home + "/.local/bin/tablet-lock-toggle.sh", "toggle"]);
    }

    function executePowerAction(action) {
        switch (action) {
        case "suspend":
            run(["systemctl", "suspend"]);
            return;
        case "hibernate":
            run(["systemctl", "hibernate"]);
            return;
        case "logout":
            run(Quickshell.env("NIRI_SOCKET") ? ["niri", "msg", "action", "quit", "--skip-confirmation"] : ["hyprctl", "dispatch", "exit"]);
            return;
        case "reboot":
            run(["systemctl", "reboot"]);
            return;
        case "shutdown":
            run(["systemctl", "poweroff"]);
        }
    }

    Process {
        running: true
        command: ["input-profile", "json"]
        stdout: StdioCollector {
            onStreamFinished: root.inputProfilesInstalled = (root.parseJson(text).profiles || []).length > 0
        }
    }

    Process {
        id: chargeLimitProcess

        onExited: BatteryService.refresh()
    }

    Process {
        id: clockLimitsProcess

        onExited: root.runQueuedClockLimits()
    }

    Process {
        id: joystickLedsProcess

        onExited: {
            const args = root.queuedJoystickLeds;
            root.queuedJoystickLeds = [];
            if (args.length > 0)
                root.applyJoystickLeds(args);
            else
                powerStatus.refresh();
        }
    }

    PollingCommand {
        id: recordingStatus

        command: ["screen-record", "json"]
        interval: 1000
        active: root.polling
        onOutput: text => root.recordingState = root.parseJson(text).state || "idle"
    }

    PollingCommand {
        id: powerStatus

        command: ["power-profile", "json"]
        interval: 5000
        active: root.polling
        onOutput: text => {
            const status = root.parseJson(text);
            root.powerProfileAvailable = "profile" in status;
            root.powerProfile = status.profile || "unknown";
            root.fanAvailable = typeof status.rpm === "number";
            root.fanRpm = status.rpm || 0;
            root.temperature = status.temperature || 0;
            root.boardCommands = status.commands || [];
            if (!clockLimitsProcess.running && root.queuedClockLimits.length === 0)
                root.clockLimits = (status.board || {}).clocks || [];
            const leds = (status.board || {}).leds;
            if (leds && !joystickLedsProcess.running) {
                root.joystickLedColor = leds.color;
                root.joystickLedBrightness = leds.brightness;
            }
        }
    }

    // The rate changes some time after its cause, also when no menu is open.
    Timer {
        id: refreshSettle

        interval: 6000
    }

    Connections {
        target: BatteryService

        function onStatusChanged() {
            refreshSettle.restart();
        }
    }

    PollingCommand {
        id: refreshStatus

        command: ["auto_refresh", "json"]
        interval: 2000
        active: root.polling || refreshSettle.running
        onOutput: text => {
            const status = root.parseJson(text);
            root.refreshPolicy = status.policy || "unknown";
            root.refreshRate = Math.round(status.current || 0);
            root.refreshMinRate = Math.round(status.min || 0);
            root.refreshMaxRate = Math.round(status.max || 0);
        }
    }

    PollingCommand {
        id: inputProfileStatus

        command: ["input-profile", "json"]
        interval: 3000
        active: root.polling
        onOutput: text => {
            const status = root.parseJson(text);
            root.inputProfiles = status.profiles || [];
            root.inputProfile = status.app_selected || status.selected || "";
            root.lowLatencyAvailable = typeof status.low_latency === "boolean";
            root.lowLatency = status.low_latency === true;
        }
    }

    PollingCommand {
        id: awakeStatus

        command: [root.home + "/.local/bin/caffeinate-toggle.sh", "status"]
        interval: 3000
        active: root.polling
        onOutput: text => root.awake = text.trim() === "true"
    }

    PollingCommand {
        command: ["busctl", "--json=short", "call", "org.freedesktop.login1", "/org/freedesktop/login1", "org.freedesktop.login1.Manager", "CanSuspend"]
        interval: 10000
        active: root.polling
        onOutput: text => root.canSuspend = root.logindAllows(text)
    }

    PollingCommand {
        command: ["busctl", "--json=short", "call", "org.freedesktop.login1", "/org/freedesktop/login1", "org.freedesktop.login1.Manager", "CanHibernate"]
        interval: 10000
        active: root.polling
        onOutput: text => root.canHibernate = root.logindAllows(text)
    }

    PollingCommand {
        id: rotationStatus

        command: [root.home + "/.local/bin/rotation-lock-toggle.sh", "json"]
        interval: 3000
        active: root.polling
        onOutput: text => {
            const lock = root.parseJson(text);
            root.rotationLockAvailable = lock.available === true;
            root.rotationLocked = lock.locked === true;
        }
    }

    PollingCommand {
        id: tabletStatus

        command: [root.home + "/.local/bin/tablet-lock-toggle.sh", "json"]
        interval: 3000
        active: root.polling
        onOutput: text => {
            const lock = root.parseJson(text);
            root.tabletLockAvailable = lock.available === true;
            root.tabletLocked = lock.locked === true;
        }
    }
}
