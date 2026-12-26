{ pkgs }:
let
  cli = ../../../services/remotedesktop-cli.sh;
  rdPackage = pkgs.runCommand "remote-desktop-cli" { } ''
    mkdir -p "$out/bin"
    install -m 0755 ${cli} "$out/bin/rd.sh"
    patchShebangs "$out/bin"
  '';
  mockSystemctl = pkgs.writeShellScriptBin "systemctl" ''
    printf '%s\n' "$*" >> "$MOCK_STATE/calls"
    case "$*" in
      "is-active --quiet remotedesktop") test -e "$MOCK_STATE/headless" ;;
      "--user is-active --quiet sunshine") test -e "$MOCK_STATE/sunshine" ;;
      "--user is-active --quiet graphical-session.target") test -e "$MOCK_STATE/graphical" ;;
      "cat remotedesktop") test -e "$MOCK_STATE/headless-available" ;;
      "start remotedesktop") touch "$MOCK_STATE/headless" ;;
      "--user start sunshine") touch "$MOCK_STATE/sunshine" ;;
      "stop remotedesktop") rm -f "$MOCK_STATE/headless" ;;
      "--user stop sunshine") rm -f "$MOCK_STATE/sunshine" ;;
      *) exit 2 ;;
    esac
  '';
  mockSudo = pkgs.writeShellScriptBin "sudo" ''
    if [[ ''${1:-} == -n ]]; then
      shift
    fi
    exec "$@"
  '';
  mockTailscale = pkgs.writeShellScriptBin "tailscale" ''
    case "''${1:-}" in
      ip) printf '%s\n' 100.64.0.9 ;;
      status) printf '%s\n' '100.64.0.9 test-host.ts.example.test linux -' ;;
      *) exit 2 ;;
    esac
  '';
  mockSleep = pkgs.writeShellScriptBin "sleep" ''
    exit 0
  '';
  pending = builtins.toJSON {
    pairings = [
      {
        address = "100.64.0.20";
        id = "0123456789abcdef0123456789abcdef";
        name = "other";
      }
      {
        address = "100.64.0.9";
        id = "fedcba9876543210fedcba9876543210";
        name = "handheld";
      }
    ];
  };
  mockCurl = pkgs.writeShellScriptBin "curl" ''
    printf '%s\n' "$*" >> "$MOCK_STATE/curl"
    case "$*" in
      *"-X POST"*) printf '%s\n' '{"status":true}' ;;
      *) printf '%s\n' ${pkgs.lib.escapeShellArg pending} ;;
    esac
  '';
in
pkgs.runCommand "remote-desktop-cli"
  {
    nativeBuildInputs = [
      pkgs.coreutils
      pkgs.gawk
      pkgs.jq
      pkgs.python3
      mockCurl
      mockSleep
      mockSudo
      mockSystemctl
      mockTailscale
      rdPackage
    ];
  }
  ''
    export MOCK_STATE="$TMPDIR/state"
    mkdir -p "$MOCK_STATE"

    # Sunshine is ready once its port accepts connections.
    export SUNSHINE_PORT=47989
    python3 -m http.server --bind 127.0.0.1 "$SUNSHINE_PORT" > /dev/null 2>&1 &
    for _ in $(seq 1 50); do
      (exec 3<> "/dev/tcp/127.0.0.1/$SUNSHINE_PORT") 2> /dev/null && break
      ${pkgs.coreutils}/bin/sleep 0.1
    done

    SYSTEMCTL=systemctl SUDO=sudo rd.sh status > "$TMPDIR/status-stopped"
    grep -qx 'Remote desktop: STOPPED' "$TMPDIR/status-stopped"
    grep -qx 'Moonlight target: test-host.ts.example.test' "$TMPDIR/status-stopped"
    grep -qx 'Moonlight IP:     100.64.0.9' "$TMPDIR/status-stopped"

    touch "$MOCK_STATE/graphical"
    SYSTEMCTL=systemctl SUDO=sudo rd.sh start > "$TMPDIR/start-desktop"
    test -e "$MOCK_STATE/sunshine"
    grep -qx 'Graphical session detected. Starting Sunshine for current display...' "$TMPDIR/start-desktop"

    SYSTEMCTL=systemctl SUDO=sudo rd.sh stop > "$TMPDIR/stop-desktop"
    test ! -e "$MOCK_STATE/sunshine"
    grep -qx 'Stopping Sunshine...' "$TMPDIR/stop-desktop"

    rm -f "$MOCK_STATE/graphical"
    touch "$MOCK_STATE/headless-available"
    SYSTEMCTL=systemctl SUDO=sudo rd.sh start > "$TMPDIR/start-headless"
    test -e "$MOCK_STATE/headless"
    grep -qx 'No graphical session. Starting headless Hyprland + Sunshine...' "$TMPDIR/start-headless"

    SYSTEMCTL=systemctl SUDO=sudo rd.sh stop > "$TMPDIR/stop-headless"
    test ! -e "$MOCK_STATE/headless"
    grep -qx 'Stopping headless remote desktop...' "$TMPDIR/stop-headless"
    test "$(tail -n 1 "$MOCK_STATE/calls")" = "--user start --no-block game-saves.service"

    SSH_CONNECTION="100.64.0.9 50000 100.64.0.1 22" rd.sh pair 1234 handheld-0
    grep -q '"pairing_id":"fedcba9876543210fedcba9876543210"' "$MOCK_STATE/curl"
    grep -q '"pin":"1234"' "$MOCK_STATE/curl"
    grep -q '"name":"handheld-0"' "$MOCK_STATE/curl"
    if SSH_CONNECTION= rd.sh pair 1234 handheld-0; then exit 1; fi

    # Every directory with start.sh in the games directory is a game, and nothing else.
    export GAMES_DIR="$TMPDIR/games" SUNSHINE_CONFIG_DIR="$TMPDIR/sunshine" XDG_RUNTIME_DIR="$TMPDIR/run"
    mkdir -p "$GAMES_DIR/Tux Racer" "$GAMES_DIR/Pong" "$GAMES_DIR/悪魔城 🦇" "$GAMES_DIR/Notes" "$GAMES_DIR/Old" "$XDG_RUNTIME_DIR"
    printf '#!/bin/sh\n' > "$GAMES_DIR/Tux Racer/start.sh"
    printf '#!/bin/sh\n' > "$GAMES_DIR/Pong/start.sh"
    printf '#!/bin/sh\n' > "$GAMES_DIR/悪魔城 🦇/start.sh"
    printf 'not a game\n' > "$GAMES_DIR/Notes/readme.txt"
    printf '#!/bin/sh\n' > "$GAMES_DIR/Old/Old.sh"
    test "$(rd.sh games)" = '["Pong","Tux Racer","悪魔城 🦇"]'

    rd.sh apps desktop
    test "$(jq -c '[.apps[].name]' "$SUNSHINE_CONFIG_DIR/apps.json")" = '["Desktop","Pong","Tux Racer","悪魔城 🦇"]'
    command=$(jq -r '.apps[] | select(.name == "Tux Racer") | .cmd' "$SUNSHINE_CONFIG_DIR/apps.json")
    case $command in *" "*" "*) echo "the command of a game must split into two words: $command" >&2; exit 1 ;; esac
    test "$(readlink "''${command#* }")" = "$GAMES_DIR/Tux Racer/start.sh"
    test "$(jq -r '.apps[] | select(.name == "Tux Racer") | ."working-dir"' "$SUNSHINE_CONFIG_DIR/apps.json")" = "$GAMES_DIR/Tux Racer"

    rd.sh apps
    test "$(jq -c '[.apps[].name]' "$SUNSHINE_CONFIG_DIR/apps.json")" = '["Pong","Tux Racer","悪魔城 🦇"]'
    if rd.sh apps laptop; then exit 1; fi

    # The games are in pc. A host that has not moved them yet has them in the folder above.
    unset GAMES_DIR
    export HOME="$TMPDIR/home"
    mkdir -p "$HOME/Desktop/Games/Old Place"
    printf '#!/bin/sh\n' > "$HOME/Desktop/Games/Old Place/start.sh"
    test "$(rd.sh games)" = '["Old Place"]'
    mkdir -p "$HOME/Desktop/Games/pc/New Place"
    printf '#!/bin/sh\n' > "$HOME/Desktop/Games/pc/New Place/start.sh"
    test "$(rd.sh games)" = '["New Place"]'

    touch "$out"
  ''
