# Opens each menu at the size of the handheld, with everything in it visible,
# and fails if a part of it is outside the screen.
{ pkgs }:
let
  # 1920x1080 at the scales of Hyprland and of the shell, without the margins.
  height = 540 - 8 * 2;

  probe = pkgs.writeText "probe.qml" ''
    import QtQuick
    import Quickshell

    ShellRoot {
        PanelWindow {
            id: window

            readonly property var menus: ["control", "network", "bluetooth", "audio", "microphone", "brightness", "battery", "device", "clock", "deadlines", "notifications", "recording", "power", "quit", "apps", "tray", "disks", "tailscale"]
            property int index: 0

            // A menu must fit with all its parts, also with those that this machine lacks.
            function reveal(item) {
                for (const child of item.children) {
                    if ((child as ControlTile) || (child as QuickToggle) || (child as HeaderButton))
                        child.visible = true;
                    window.reveal(child);
                }
            }

            // The rows of a list may be outside, because the list scrolls.
            function outside(item, surface) {
                const found = [];
                for (const child of item.children) {
                    if (!child.visible || child.width <= 0 || child.height <= 0)
                        continue;
                    const area = child.mapToItem(surface, 0, 0, child.width, child.height);
                    if (area.y + area.height > surface.height + 1 || area.x + area.width > surface.width + 1 || area.y < -1)
                        found.push(`''${child} at ''${Math.round(area.x)},''${Math.round(area.y)} with ''${Math.round(area.width)}x''${Math.round(area.height)}`);
                    else if (!(child as Flickable) && !child.clip)
                        found.push(...window.outside(child, surface));
                }
                return found;
            }

            implicitWidth: 960
            implicitHeight: ${toString height}
            color: "black"

            MenuSurface {
                id: surface

                width: implicitWidth
                height: Math.min(implicitHeight, ${toString height})
                menu: window.menus[window.index]
            }

            Timer {
                interval: 400
                repeat: true
                running: true
                property bool revealed: false
                onTriggered: {
                    if (!revealed) {
                        window.reveal(surface);
                        revealed = true;
                        return;
                    }
                    revealed = false;
                    const problems = window.outside(surface, surface);
                    console.info(`FIT ''${surface.menu} needs ''${Math.round(surface.implicitHeight)} of ${toString height}: ''${problems.length === 0 ? "ok" : `CUT ''${problems.slice(0, 3).join("; ")}`}`);
                    if (window.index === window.menus.length - 1) {
                        console.info("FIT done");
                        running = false;
                    } else {
                        window.index += 1;
                    }
                }
            }
        }
    }
  '';
in
pkgs.runCommand "quickshell-fit"
  {
    nativeBuildInputs = [
      pkgs.quickshell
      pkgs.sway-unwrapped
    ];
    src = ../../../home/common/config/quickshell;
    WLR_BACKENDS = "headless";
    WLR_RENDERER = "pixman";
    WLR_LIBINPUT_NO_DEVICES = "1";
    QT_QPA_PLATFORM = "wayland";
    QT_QUICK_BACKEND = "software";
    QS_DISABLE_CRASH_HANDLER = "1";
    QUICKSHELL_CONSOLE = "1";
    FONTCONFIG_FILE = pkgs.makeFontsConf {
      fontDirectories = [
        pkgs.roboto
        pkgs.material-symbols
        pkgs.jetbrains-mono
      ];
    };
    LANG = "C.UTF-8";
  }
  ''
    export HOME="$TMPDIR/home" XDG_RUNTIME_DIR="$TMPDIR/run"
    mkdir -p "$HOME"
    mkdir -m 0700 "$XDG_RUNTIME_DIR"
    cp -r "$src" ./shell
    chmod -R +w ./shell
    cp ${probe} ./shell/probe.qml

    sway --config ${pkgs.writeText "sway-config" "xwayland disable\noutput HEADLESS-1 mode 1920x1080 scale 2\n"} > "$TMPDIR/sway.log" 2>&1 &
    for _ in $(seq 1 100); do
      socket=$(find "$XDG_RUNTIME_DIR" -maxdepth 1 -type s -name 'wayland-*' -print -quit)
      [[ -n $socket ]] && break
      sleep 0.1
    done
    export WAYLAND_DISPLAY=''${socket##*/}

    qs --no-color --path "$PWD/shell/probe.qml" > "$TMPDIR/shell.log" 2>&1 &
    for _ in $(seq 1 600); do
      grep -q 'FIT done' "$TMPDIR/shell.log" && break
      sleep 0.1
    done
    grep -o 'FIT .*' "$TMPDIR/shell.log" || cat "$TMPDIR/shell.log"
    grep -q 'FIT done' "$TMPDIR/shell.log"
    ! grep 'CUT' "$TMPDIR/shell.log"
    touch "$out"
  ''
