{ pkgs }:
let
  swayConfig = pkgs.writeText "sway-config" ''
    xwayland disable
  '';
in
pkgs.runCommand "quickshell-load"
  {
    nativeBuildInputs = [
      pkgs.coreutils
      pkgs.findutils
      pkgs.gnugrep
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
    LANG = "C.UTF-8";
  }
  ''
    export HOME="$TMPDIR/home" XDG_RUNTIME_DIR="$TMPDIR/run"
    mkdir -p "$HOME"
    mkdir -m 0700 "$XDG_RUNTIME_DIR"
    cp -r "$src" ./shell
    chmod -R +w ./shell

    sway --config ${swayConfig} > "$TMPDIR/sway.log" 2>&1 &
    socket=
    for _ in $(seq 1 100); do
      socket=$(find "$XDG_RUNTIME_DIR" -maxdepth 1 -type s -name 'wayland-*' -print -quit)
      [[ -n $socket ]] && break
      sleep 0.1
    done
    if [[ -z $socket ]]; then
      cat "$TMPDIR/sway.log" >&2
      echo "quickshell-load: sway did not start" >&2
      exit 1
    fi
    export WAYLAND_DISPLAY=''${socket##*/}

    load() {
      local mode=$1 log="$TMPDIR/$1.log" pid
      shift
      env "$@" qs --no-color --path "$PWD/shell" > "$log" 2>&1 &
      pid=$!
      for _ in $(seq 1 600); do
        grep -q 'Configuration Loaded' "$log" && break
        kill -0 "$pid" 2> /dev/null || break
        sleep 0.1
      done
      kill -KILL "$pid" 2> /dev/null || true
      wait "$pid" || true
      cat "$log"
      # The commands and services of a session are absent, so their warnings are
      # expected. Only the errors of the QML engine fail the check.
      if grep -E 'Failed to load configuration|Illegal property name|is not a type|Type [^ ]+ unavailable' "$log" >&2; then
        echo "quickshell-load: the $mode shell has a load error" >&2
        exit 1
      fi
      if ! grep -q 'Configuration Loaded' "$log"; then
        echo "quickshell-load: the $mode shell did not load" >&2
        exit 1
      fi
    }

    load desktop
    load console QUICKSHELL_CONSOLE=1

    touch "$out"
  ''
