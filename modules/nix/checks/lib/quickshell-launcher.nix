# Starts, leaves and ends games and streams with the launcher of the home
# screen. The unit of a game is a script here, and its window belongs to the test.
{ pkgs }:
let
  probe = pkgs.writeText "probe.qml" ''
    import QtQuick
    import Quickshell
    import Quickshell.Wayland

    ShellRoot {
        id: probe

        readonly property bool restarted: Quickshell.env("QA_RESTARTED") === "1"
        readonly property var pong: ({
                id: "games/pong",
                title: "pong",
                game: true,
                command: ["pong"]
            })
        // The windows that got the request to close, which ends a real stream with its game.
        property int closed: 0
        property var steps: probe.restarted ? probe.afterRestart() : probe.scenario()
        property var step: null
        property int waits: 0

        function streamed(title, fields) {
            return Object.assign({
                id: `box/''${title}`,
                title: title,
                host: "box",
                command: ["stream", "start", "box", title],
                release: ["stream", "stop", "box"],
                window: " - Moonlight$",
                reports: true
            }, fields);
        }

        function launch(item) {
            Launcher.launch(item, Qt.rect(0, 0, 100, 100));
        }

        // The unit of the game in front ends with this exit status.
        function endUnit(status) {
            Quickshell.execDetached(["sh", "-c", `echo ''${status} > "$QA/end"`]);
        }

        function choices() {
            return card.choices.map(choice => choice.text).join(", ");
        }

        function choose(text) {
            card.choices.find(choice => choice.text === text).activate();
        }

        // The button that has the focus. A window without a keyboard is not
        // active, so it does not tell this itself.
        function focused(item) {
            for (const child of item.children) {
                const text = (child as ActionArea)?.focus ? item.text : probe.focused(child);
                if (text)
                    return text;
            }
            return "";
        }

        function* play(item) {
            probe.launch(item);
            yield* probe.show(item);
        }

        function* show(item) {
            yield [`''${item.title} starts`, () => Launcher.phase === Launcher.Phase.Starting && Launcher.process !== null];
            app.visible = true;
            yield [`''${item.title} runs`, () => Launcher.phase === Launcher.Phase.Running];
        }

        function* scenario() {
            const alpha = probe.streamed("Alpha", { game: true });
            const beta = probe.streamed("Beta", { game: true });
            const desktop = probe.streamed("Desktop", {});
            const home = () => Launcher.home && Launcher.process === null;

            yield* probe.play(probe.pong);
            menu.menu = "quit";
            yield ["the question has Cancel in front", () => probe.focused(menu) === "Cancel"];
            menu.menu = "";
            yield ["a game of this device cannot stay open", () => !Launcher.held];
            Launcher.leave();
            yield ["a game of this device cannot be left", () => Launcher.phase === Launcher.Phase.Running];
            Launcher.quit();
            yield ["a game ends when its window closes", () => home() && probe.closed === 1];

            yield* probe.play(alpha);
            yield ["the host has the game of the stream", () => Launcher.held];
            Launcher.leave();
            yield ["a stream that the user leaves keeps its game", () => home() && OpenGames.has(alpha) && probe.closed === 1];

            probe.launch(beta);
            yield ["another game of the host asks first", () => Launcher.phase === Launcher.Phase.Blocked && probe.choices() === "Back, End and start"];
            probe.choose("Back");
            yield ["Back keeps the open game", () => home() && OpenGames.has(alpha)];

            probe.launch(alpha);
            yield ["a game that is open can stay open while its stream starts", () => Launcher.phase === Launcher.Phase.Starting && probe.choices() === "Leave stream, End game"];
            probe.choose("Leave stream");
            yield ["a stream that did not start yet keeps its game", () => home() && OpenGames.has(alpha)];

            yield* probe.play(alpha);
            probe.endUnit(75);
            yield ["a stream reconnects", () => Launcher.phase === Launcher.Phase.Starting];
            app.visible = false;
            yield ["a lost stream asks", () => Launcher.phase === Launcher.Phase.Failed && probe.choices() === "Retry, Leave stream, End game"];
            probe.choose("Leave stream");
            yield ["a lost stream keeps its game", () => home() && OpenGames.has(alpha)];

            probe.launch(beta);
            probe.choose("End and start");
            yield* probe.show(beta);
            yield ["the new game takes the place of the open one", () => OpenGames.has(beta) && !OpenGames.has(alpha)];
            Launcher.quit();
            yield ["a stream ends its game when its window closes", () => home() && !OpenGames.has(beta) && probe.closed === 2];

            yield* probe.play(desktop);
            yield ["a desktop is not a game that stays open", () => !Launcher.held];
            Launcher.quit();
            yield ["a desktop ends when its window closes", () => home() && probe.closed === 3];

            yield* probe.play(alpha);
            Launcher.leave();
            yield ["the game stays open for the next session", () => home() && OpenGames.has(alpha)];
        }

        function* afterRestart() {
            const alpha = probe.streamed("Alpha", { game: true });
            yield ["an open game is known after a restart", () => OpenGames.has(alpha)];
            probe.launch(probe.streamed("Beta", { game: true }));
            yield ["another game asks after a restart", () => Launcher.phase === Launcher.Phase.Blocked];
        }

        Connections {
            target: Launcher

            // The window of a stream goes away with its unit.
            function onProcessChanged() {
                if (Launcher.process === null)
                    app.visible = false;
            }
        }

        FloatingWindow {
            id: app

            visible: false
            title: "qa - Moonlight"
            onClosed: {
                probe.closed += 1;
                probe.endUnit(0);
            }
        }

        PanelWindow {
            implicitWidth: 960
            implicitHeight: 540
            visible: menu.menu.length > 0
            WlrLayershell.layer: WlrLayer.Overlay
            WlrLayershell.keyboardFocus: WlrKeyboardFocus.Exclusive

            MenuSurface {
                id: menu

                anchors.fill: parent
                input: MenuFocus.Input.Directional
            }
        }

        BootCard {
            id: card

            interactive: true
        }

        Timer {
            interval: 50
            repeat: true
            running: true
            onTriggered: {
                if (probe.step && !probe.step[1]()) {
                    probe.waits += 1;
                    if (probe.waits > 400) {
                        console.info(`QA failed: ''${probe.step[0]} (phase ''${Launcher.phase}, held ''${Launcher.held}, closed ''${probe.closed}, choices ''${probe.choices()})`);
                        running = false;
                    }
                    return;
                }
                if (probe.step)
                    console.info(`QA ok: ''${probe.step[0]}`);
                probe.waits = 0;
                const next = probe.steps.next();
                probe.step = next.value ?? null;
                if (next.done) {
                    console.info("QA done");
                    running = false;
                }
            }
        }
    }
  '';

  # Runs the commands of the shell, and stands for the unit of a game.
  systemdRun = pkgs.writeShellScriptBin "systemd-run" ''
    title= before=
    while (($# > 0)); do
      case $1 in
        --scope) scope=1 ;;
        --description=*) title=''${1#*=} ;;
        --property=ExecStartPre=*) before=" after ''${1#*=*=}" ;;
        --)
          shift
          break
          ;;
      esac
      shift
    done
    [[ -z ''${scope:-} ]] || exec "$@"
    rm -f "$QA/end"
    echo "start $title$before" >> "$QA/log"
    until [[ -s $QA/end ]]; do sleep 0.05; done
    status=$(< "$QA/end")
    if ((status == 75)); then
      echo "status: Reconnecting to box"
      sleep 1
      echo "error: The connection to box was lost." >&2
      sleep 0.2
    fi
    exit "$status"
  '';
  systemctl = pkgs.writeShellScriptBin "systemctl" ''
    case "$*" in
      "--user kill --signal=USR1 console-"*) echo "leave" >> "$QA/log" ;;
      "--user stop --no-block console-"*) echo "stop" >> "$QA/log" ;;
      *) exit 0 ;;
    esac
    echo 255 > "$QA/end"
  '';
  stream = pkgs.writeShellScriptBin "stream" ''
    echo "release $*" >> "$QA/log"
  '';
in
pkgs.runCommand "quickshell-launcher"
  {
    nativeBuildInputs = [
      pkgs.quickshell
      pkgs.sway-unwrapped
      systemdRun
      systemctl
      stream
    ];
    src = ../../../home/common/config/quickshell;
    WLR_BACKENDS = "headless";
    WLR_RENDERER = "pixman";
    WLR_LIBINPUT_NO_DEVICES = "1";
    QT_QPA_PLATFORM = "wayland";
    QT_QUICK_BACKEND = "software";
    QS_DISABLE_CRASH_HANDLER = "1";
    QUICKSHELL_CONSOLE = "1";
    LANG = "C.UTF-8";
  }
  ''
    export HOME="$TMPDIR/home" XDG_RUNTIME_DIR="$TMPDIR/run" QA="$TMPDIR/qa"
    mkdir -p "$HOME/.local/share/game-library" "$QA"
    mkdir -m 0700 "$XDG_RUNTIME_DIR"
    cp -r "$src" ./shell
    chmod -R +w ./shell
    cp ${probe} ./shell/probe.qml

    sway --config ${pkgs.writeText "sway-config" "xwayland disable\n"} > "$TMPDIR/sway.log" 2>&1 &
    for _ in $(seq 1 100); do
      socket=$(find "$XDG_RUNTIME_DIR" -maxdepth 1 -type s -name 'wayland-*' -print -quit)
      [[ -n $socket ]] && break
      sleep 0.1
    done
    export WAYLAND_DISPLAY=''${socket##*/}

    run() {
      local log="$TMPDIR/$1.log" pid
      shift
      env "$@" qs --no-color --path "$PWD/shell/probe.qml" > "$log" 2>&1 &
      pid=$!
      for _ in $(seq 1 1200); do
        grep -qE 'QA (done|failed)' "$log" && break
        sleep 0.1
      done
      kill -KILL "$pid" 2> /dev/null || true
      grep -o 'QA .*' "$log" || cat "$log"
      if ! grep -q 'QA done' "$log"; then
        cat "$QA/log" "$log" >&2
        exit 1
      fi
    }
    run session QA_RESTARTED=0
    run restarted QA_RESTARTED=1

    # The signal can come more than one time for one stream. Nothing but the
    # choice of the user gives a host the command to stop.
    uniq "$QA/log" > "$QA/commands"
    diff - "$QA/commands" << 'EOF'
    start pong
    start Alpha
    leave
    start Alpha
    leave
    start Alpha
    start Beta after -"stream" "stop" "box"
    start Desktop
    start Alpha
    leave
    EOF
    touch "$out"
  ''
