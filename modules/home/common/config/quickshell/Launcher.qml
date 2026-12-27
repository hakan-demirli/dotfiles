pragma Singleton
pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Wayland

// Starts the games of the home screen and follows them until they end. A card
// grows from the tile of the game and hides its windows until the game shows
// its first picture, and again while the game ends. The screen never shows a
// window that is not the game.
Singleton {
    id: root

    enum Phase {
        Home,
        Starting,
        Running,
        Closing,
        Failed
    }

    property int phase: Launcher.Phase.Home
    // The game of the card: the one that starts, runs or ended last.
    property var item: null
    property rect origin: Qt.rect(0, 0, 0, 0)
    property string status: ""
    property string error: ""
    // 0 is the tile of the game and 1 is the card that fills the screen.
    property real growth: 0
    // The opacity of the curtain, which shows the card above the windows.
    property real veil: 0
    // The part of the screen that a finger pulled the card over the game in front.
    property real pull: 0
    // The unit and the process of the game. An app that the home screen did
    // not start has neither.
    property string unit: ""
    property var process: null
    // The user ended the game, so its end is not a failure.
    property bool quitting: false
    // The stream lost its host and starts again.
    property bool reconnecting: false
    // The host of the stream has the game, which goes on without the stream.
    property bool held: false
    // The windows of the stream that lost its host. None of them is the game.
    property var past: []
    property int serial: 0

    readonly property var windows: ToplevelManager.toplevels.values
    readonly property bool anyWindow: windows.length > 0
    // A game with a window pattern shows its picture in the window with that title.
    readonly property bool gameWindow: {
        const windows = root.windows.filter(window => !root.past.includes(window));
        const pattern = root.item?.window ?? "";
        if (pattern.length === 0)
            return windows.length > 0;
        const expression = new RegExp(pattern);
        return windows.some(window => expression.test(window.title ?? ""));
    }
    readonly property bool home: root.phase === Launcher.Phase.Home && !root.anyWindow
    readonly property bool busy: root.phase === Launcher.Phase.Starting || root.phase === Launcher.Phase.Closing
    readonly property bool curtain: root.busy || root.phase === Launcher.Phase.Failed || root.veil > 0 || root.pull > 0
    // The game that has the screen, from its start to its end.
    readonly property string game: root.item && root.phase !== Launcher.Phase.Home && root.phase !== Launcher.Phase.Failed ? root.item.id : ""
    // The card of a game that failed asks for a decision, so it takes the input.
    // No surface of the shell has the keyboard while a game starts: the
    // compositor gives a new window the focus and the whole screen only then.
    readonly property bool cardInput: root.phase === Launcher.Phase.Failed
    readonly property bool navigation: root.home || root.cardInput

    function launch(item, origin) {
        if (root.phase !== Launcher.Phase.Home && root.phase !== Launcher.Phase.Failed)
            return;
        root.item = item;
        root.origin = origin;
        root.status = "";
        root.error = "";
        root.quitting = false;
        root.reconnecting = false;
        root.held = false;
        root.past = [];
        root.phase = Launcher.Phase.Starting;
        veilAnimation.stop();
        root.veil = 1;
        growthAnimation.to = 1;
        growthAnimation.restart();
        root.serial += 1;
        root.unit = `console-${Date.now()}-${root.serial}.service`;
        if (HudService.covers(item))
            HudService.prepare(item);
        root.process = processComponent.createObject(root, {
            unit: root.unit,
            entry: item
        });
        root.process.running = true;
        startTimeout.restart();
    }

    function retry() {
        if (root.phase !== Launcher.Phase.Failed)
            return;
        const held = root.held;
        root.launch(root.item, root.origin);
        root.held = held;
    }

    // The process of the game tells what it does. A stream that already showed
    // the game tells it when it starts again, so the card comes back.
    function report(status) {
        root.status = status;
        if (root.quitting || root.phase !== Launcher.Phase.Running && root.phase !== Launcher.Phase.Closing)
            return;
        settle.stop();
        killTimeout.stop();
        linger.stop();
        veilAnimation.stop();
        pullAnimation.stop();
        growthAnimation.stop();
        root.pull = 0;
        root.growth = 1;
        root.veil = 1;
        root.reconnecting = true;
        // The phase comes first: a game without its window ends in the other phases.
        root.phase = Launcher.Phase.Starting;
        root.past = [...root.windows];
    }

    // Leaves the card of a game that failed. The host of a lost stream keeps
    // the game for a retry, so it gets the release command here.
    function dismiss() {
        if (root.phase !== Launcher.Phase.Failed)
            return;
        if (root.item.release)
            SystemActions.run(root.item.release);
        root.toHome();
    }

    // Ends the game in front. The curtain comes first, so the windows close behind it.
    function quit() {
        if (root.phase === Launcher.Phase.Starting) {
            // The curtain stays until the game is gone: it can show a window while it stops.
            startTimeout.stop();
            settle.stop();
            root.status = "";
            root.quitting = true;
            root.phase = Launcher.Phase.Closing;
            root.stopUnit();
            root.finish();
            return;
        }
        if (root.phase !== Launcher.Phase.Running)
            return;
        root.quitting = true;
        root.phase = Launcher.Phase.Closing;
        veilAnimation.to = 1;
        veilAnimation.duration = Theme.duration.short3;
        veilAnimation.restart();
    }

    // The card follows the finger that pulls it up from the bottom edge.
    function pullTo(part) {
        if (root.phase !== Launcher.Phase.Running)
            return;
        pullAnimation.stop();
        root.pull = Math.max(0, Math.min(1, part));
    }

    // The game ends when the card is high enough, and the card goes back down when it is not.
    function letGo() {
        if (root.phase !== Launcher.Phase.Running || root.pull === 0)
            return;
        if (root.pull >= 0.15) {
            root.quitting = true;
            root.phase = Launcher.Phase.Closing;
        }
        pullAnimation.to = root.phase === Launcher.Phase.Closing ? 1 : 0;
        pullAnimation.restart();
    }

    function closeWindows() {
        for (const window of root.windows)
            window.close();
        killTimeout.start();
    }

    function stopUnit() {
        if (root.unit.length > 0)
            SystemActions.run(["systemctl", "--user", "stop", "--no-block", root.unit]);
    }

    function toHome() {
        startTimeout.stop();
        settle.stop();
        killTimeout.stop();
        linger.stop();
        veilAnimation.stop();
        pullAnimation.stop();
        root.veil = 0;
        root.pull = 0;
        root.unit = "";
        root.process = null;
        root.reconnecting = false;
        root.held = false;
        root.past = [];
        HudService.release();
        root.phase = Launcher.Phase.Home;
        growthAnimation.to = 0;
        growthAnimation.restart();
        Library.refresh();
    }

    function fail(message) {
        startTimeout.stop();
        settle.stop();
        killTimeout.stop();
        linger.stop();
        veilAnimation.stop();
        pullAnimation.stop();
        growthAnimation.stop();
        root.pull = 0;
        root.growth = 1;
        root.veil = 1;
        root.reconnecting = false;
        root.error = message;
        root.phase = Launcher.Phase.Failed;
    }

    // The window in front fills the screen and has the input. A window that
    // opened while a panel of the shell had the keyboard got neither.
    function front() {
        const window = root.windows.find(window => window.activated) ?? root.windows[root.windows.length - 1];
        if (!window)
            return;
        if (!window.fullscreen)
            window.fullscreen = true;
        if (!window.activated)
            window.activate();
    }

    function reveal() {
        startTimeout.stop();
        root.status = "";
        root.quitting = false;
        root.reconnecting = false;
        root.held = !!root.item?.release;
        root.front();
        // The user plays a game from the moment that it shows its picture.
        if (root.phase === Launcher.Phase.Starting && root.item?.game)
            Recent.played(root.item.id);
        root.phase = Launcher.Phase.Running;
        veilAnimation.to = 0;
        veilAnimation.duration = Theme.duration.medium2;
        veilAnimation.restart();
    }

    // The game is over when its windows are gone and its processes ended. The
    // curtain stays for that time, because a game can show one more window
    // while it ends. That window closes too, because the curtain hides it.
    function finish() {
        if (root.anyWindow) {
            if (root.veil === 1)
                root.closeWindows();
            return;
        }
        if (root.process)
            linger.start();
        else
            root.toHome();
    }

    // A word of a command line in a unit: systemd expands % and $ in it.
    function unitWord(word) {
        return `"${word.replace(/\\/g, "\\\\").replace(/"/g, '\\"').replace(/%/g, "%%").replace(/\$/g, "$$$$")}"`;
    }

    function follow() {
        // Only a console has a home screen that owns the windows.
        if (!SystemActions.consoleShell)
            return;
        switch (root.phase) {
        case Launcher.Phase.Home:
            // An app that the home screen did not start has no card.
            if (root.anyWindow) {
                growthAnimation.stop();
                root.growth = 0;
                root.item = null;
                root.unit = "";
                root.process = null;
                root.phase = Launcher.Phase.Running;
                root.front();
            }
            break;
        case Launcher.Phase.Starting:
            if (root.gameWindow)
                settle.start();
            else
                settle.stop();
            break;
        case Launcher.Phase.Running:
            if (root.gameWindow) {
                root.front();
                break;
            }
            veilAnimation.stop();
            root.veil = 1;
            root.phase = Launcher.Phase.Closing;
            root.finish();
            break;
        case Launcher.Phase.Closing:
            root.finish();
            break;
        }
    }

    function ended(process, code) {
        if (process === root.process) {
            root.process = null;
            if (code !== 0 && process.problem.length > 0 && !root.quitting) {
                root.fail(process.problem);
            } else if (root.phase === Launcher.Phase.Starting) {
                if (code === 0)
                    root.toHome();
                else
                    root.fail(`${root.item.title} did not start.`);
            } else if (root.phase === Launcher.Phase.Closing) {
                root.finish();
            }
        }
        process.destroy();
    }

    // A handler runs before the values that follow from its own value change,
    // so each value that decides the phase has a handler.
    onWindowsChanged: root.follow()
    onAnyWindowChanged: root.follow()
    onGameWindowChanged: root.follow()

    NumberAnimation {
        id: growthAnimation

        target: root
        property: "growth"
        duration: Theme.duration.medium2
        easing.type: Easing.OutCubic
    }

    NumberAnimation {
        id: veilAnimation

        target: root
        property: "veil"
        easing.type: Easing.InOutQuad
        onFinished: {
            if (root.phase === Launcher.Phase.Closing)
                root.closeWindows();
        }
    }

    NumberAnimation {
        id: pullAnimation

        target: root
        property: "pull"
        duration: Theme.duration.short4
        easing.type: Easing.OutCubic
        onFinished: {
            if (root.phase !== Launcher.Phase.Closing)
                return;
            // The card covers the screen now, like the curtain.
            root.veil = 1;
            root.pull = 0;
            root.closeWindows();
        }
    }

    // A window is on the screen before the game draws into it.
    Timer {
        id: settle

        interval: Theme.duration.long2
        onTriggered: root.reveal()
    }

    Timer {
        id: startTimeout

        interval: 45000
        onTriggered: {
            root.stopUnit();
            root.fail(`${root.item.title} did not start in time.`);
        }
    }

    // A game that keeps its windows does not answer, so its unit stops. A window
    // without a unit that runs can refuse to close, so it keeps the screen.
    Timer {
        id: killTimeout

        interval: 3000
        onTriggered: {
            if (!root.anyWindow)
                return;
            if (root.process)
                root.stopUnit();
            else
                root.reveal();
        }
    }

    // The processes of a game can stay after its windows. The home screen
    // does not wait for them.
    Timer {
        id: linger

        interval: 4000
        onTriggered: {
            if (root.phase === Launcher.Phase.Closing && !root.anyWindow)
                root.toHome();
        }
    }

    Component {
        id: processComponent

        Process {
            id: process

            required property string unit
            required property var entry
            property string problem: ""

            // The unit lives as long as one process of the game does. The
            // release command of the game runs when the unit ended, however it ended.
            // The words of the command are file names, which systemd must not expand.
            command: ["systemd-run", "--user", "--wait", "--pipe", "--collect", "--quiet", "--expand-environment=no", "--slice=app.slice", "--service-type=exec", "--property=ExitType=cgroup", "--property=TimeoutStopSec=5", `--unit=${process.unit}`, `--description=${process.entry.title}`, ...(process.entry.directory ? [`--working-directory=${process.entry.directory}`] : []), ...(process.entry.release ? [`--property=ExecStopPost=${process.entry.release.map(root.unitWord).join(" ")}`] : []), ...(process.entry.mangohud ? [`--setenv=MANGOHUD_CONFIGFILE=${HudService.configPath}`] : []), "--", ...(process.entry.mangohud ? ["mangohud"] : []), ...process.entry.command]
            stdout: SplitParser {
                onRead: line => {
                    if (process.entry.reports && line.startsWith("status: ") && process === root.process)
                        root.report(line.slice(8));
                }
            }
            stderr: SplitParser {
                onRead: line => {
                    if (process.entry.reports && line.startsWith("error: "))
                        process.problem = line.slice(7);
                }
            }
            onExited: code => root.ended(process, code)
        }
    }
}
