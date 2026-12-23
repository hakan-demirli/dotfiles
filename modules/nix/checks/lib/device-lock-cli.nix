{ pkgs }:
let
  bin = ../../../home/common/pkgs/bin;
  lockPackage = pkgs.runCommand "device-lock-cli" { } ''
    mkdir -p "$out/bin"
    install -m 0755 ${bin + "/device-lock-toggle.sh"} "$out/bin/device-lock-toggle.sh"
    install -m 0755 ${bin + "/rotation-lock-toggle.sh"} "$out/bin/rotation-lock-toggle.sh"
    install -m 0755 ${bin + "/tablet-lock-toggle.sh"} "$out/bin/tablet-lock-toggle.sh"
    patchShebangs "$out/bin"
  '';
  mockSystemctl = pkgs.writeShellScriptBin "systemctl" ''
    case "$*" in
      "--user is-active --quiet orientation-watcher.service") test -e "$MOCK_STATE/orientation-watcher" ;;
      "--user is-active --quiet tablet-mode-watcher.service") test -e "$MOCK_STATE/tablet-watcher" ;;
      "--user kill --kill-whom=main --signal=USR1 orientation-watcher.service")
        printf '%s\n' "$*" >> "$MOCK_STATE/signals"
        printf 0 > "$XDG_RUNTIME_DIR/orientation_lock"
        ;;
      "--user kill "*) printf '%s\n' "$*" >> "$MOCK_STATE/signals" ;;
      *) exit 1 ;;
    esac
  '';
  mockNotify = pkgs.writeShellScriptBin "notify-send" ''
    printf '%s\n' "$*" >> "$MOCK_STATE/notifications"
  '';
in
pkgs.runCommand "device-lock-cli"
  {
    nativeBuildInputs = [
      pkgs.coreutils
      lockPackage
      mockNotify
      mockSystemctl
    ];
  }
  ''
    export MOCK_STATE="$TMPDIR/mock"
    export XDG_RUNTIME_DIR="$TMPDIR/runtime"
    mkdir -p "$MOCK_STATE" "$XDG_RUNTIME_DIR"

    test "$(rotation-lock-toggle.sh status)" = false
    test "$(rotation-lock-toggle.sh json)" = '{"available":false,"locked":false}'
    rotation-lock-toggle.sh on
    test "$(cat "$XDG_RUNTIME_DIR/orientation_lock")" = 1
    test "$(rotation-lock-toggle.sh status)" = true
    grep -q 'Rotation locked.*Screen will not auto-rotate' "$MOCK_STATE/notifications"

    test "$(rotation-lock-toggle.sh json)" = '{"available":false,"locked":true}'
    touch "$MOCK_STATE/orientation-watcher"
    test "$(rotation-lock-toggle.sh json)" = '{"available":true,"locked":true}'
    rotation-lock-toggle.sh off
    test "$(cat "$XDG_RUNTIME_DIR/orientation_lock")" = 0
    grep -qx -- '--user kill --kill-whom=main --signal=USR1 orientation-watcher.service' "$MOCK_STATE/signals"
    grep -q 'Rotation unlocked.*Auto-rotate restored' "$MOCK_STATE/notifications"

    test "$(tablet-lock-toggle.sh status)" = false
    SWAYNC_TOGGLE_STATE=true tablet-lock-toggle.sh swaync
    test "$(cat "$XDG_RUNTIME_DIR/tablet_mode_lock")" = 1
    test "$(tablet-lock-toggle.sh status)" = true
    test "$(tablet-lock-toggle.sh json)" = '{"available":false,"locked":true}'
    touch "$MOCK_STATE/tablet-watcher"
    test "$(tablet-lock-toggle.sh json)" = '{"available":true,"locked":true}'
    SWAYNC_TOGGLE_STATE=false tablet-lock-toggle.sh swaync
    test "$(cat "$XDG_RUNTIME_DIR/tablet_mode_lock")" = 0
    grep -qx -- '--user kill --kill-whom=main --signal=USR2 tablet-mode-watcher.service' "$MOCK_STATE/signals"
    grep -q 'Tablet mode locked.*Hinge events will be ignored' "$MOCK_STATE/notifications"
    grep -q 'Tablet mode unlocked.*Hinge events will be honored again' "$MOCK_STATE/notifications"

    if SWAYNC_TOGGLE_STATE=invalid tablet-lock-toggle.sh swaync; then
      exit 1
    fi

    touch "$out"
  ''
