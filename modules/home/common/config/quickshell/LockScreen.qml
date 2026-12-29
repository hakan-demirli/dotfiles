pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Wayland

// The lock of a console keeps the input from the app in front, from the moment
// that the screen goes dark until a button press on the lit screen. The press
// that lights the screen does not count: the compositor keeps it.
Scope {
    id: root

    // What to do when the screen is dark. The input that lights the screen
    // stays in the compositor only when the screen was dark before it, so a
    // lock and a sleep wait for the dark screen.
    property var next: null

    function darken(next) {
        root.next = next;
        litTimeout.stop();
        screenOff.running = true;
    }

    function lock() {
        if (!LockService.locked)
            root.darken(() => LockService.locked = true);
    }

    function unlock() {
        litTimeout.stop();
        LockService.locked = false;
    }

    WlSessionLock {
        locked: LockService.locked

        WlSessionLockSurface {
            color: Theme.palette.m3surfaceContainerLowest

            Item {
                id: keys

                property int pressed: 0

                anchors.fill: parent
                focus: true

                // A button does its work when it is released, so one that is held
                // never unlocks. Its release also lights a dark screen.
                Keys.onPressed: event => {
                    event.accepted = true;
                    if (!event.isAutoRepeat)
                        keys.pressed = event.key;
                }
                Keys.onReleased: event => {
                    event.accepted = true;
                    if (event.isAutoRepeat || event.key !== keys.pressed)
                        return;
                    keys.pressed = 0;
                    if (event.key === Qt.Key_PowerOff)
                        root.darken(() => SystemActions.executePowerAction("suspend"));
                    else
                        root.unlock();
                }

                HoverHandler {
                    cursorShape: Qt.BlankCursor
                }

                SystemClock {
                    id: clock

                    precision: SystemClock.Minutes
                }

                Column {
                    anchors.centerIn: parent
                    spacing: Theme.space.small

                    Text {
                        anchors.horizontalCenter: parent.horizontalCenter
                        text: Qt.formatTime(clock.date, "HH:mm")
                        color: ShellPalette.foreground
                        font.family: Theme.font.brand
                        font.pixelSize: Theme.font.displayLargeSize
                        font.weight: Theme.font.displayLargeWeight
                    }

                    Text {
                        anchors.horizontalCenter: parent.horizontalCenter
                        text: "Press a button to unlock"
                        color: ShellPalette.foregroundMuted
                        font.family: Theme.font.plain
                        font.pixelSize: Theme.font.bodyLargeSize
                        font.weight: Theme.font.bodyLargeWeight
                    }
                }
            }
        }
    }

    Process {
        id: screenOff

        command: ["hyprctl", "dispatch", 'hl.dsp.dpms({ action = "off" })']
        onExited: {
            const next = root.next;
            root.next = null;
            if (next)
                next();
        }
    }

    Process {
        command: ["input-profile", "hold", "lock"]
        running: SystemActions.inputProfilesInstalled && LockService.locked
    }

    // A dark screen and a device that sleeps look the same, so the power
    // button must light the dark screen and not start a sleep.
    Process {
        command: ["systemd-inhibit", "--what=handle-power-key", "--mode=block", "--who=quickshell", "--why=The power button lights the locked screen", "sleep", "infinity"]
        running: LockService.locked
    }

    // The input that lights the screen ends the idle time.
    IdleMonitor {
        enabled: LockService.locked
        timeout: 0.1
        respectInhibitors: false
        onIsIdleChanged: {
            if (!isIdle && !litTimeout.running)
                litTimeout.start();
        }
    }

    Timer {
        id: litTimeout

        interval: 30000
        onTriggered: root.darken(null)
    }

    // The compositor stays locked when the shell ends, so the next shell takes
    // the lock over.
    Process {
        command: ["hyprctl", "-j", "locked"]
        running: true
        stdout: StdioCollector {
            onStreamFinished: {
                if (SystemActions.parseJson(text).locked === true)
                    LockService.locked = true;
            }
        }
    }

    IpcHandler {
        target: "lock"

        function lock(): void {
            root.lock();
        }

        function locked(): bool {
            return LockService.locked;
        }
    }
}
