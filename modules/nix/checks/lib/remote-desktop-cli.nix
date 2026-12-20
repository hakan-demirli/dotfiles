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

    SSH_CONNECTION="100.64.0.9 50000 100.64.0.1 22" rd.sh pair 1234 handheld-0
    grep -q '"pairing_id":"fedcba9876543210fedcba9876543210"' "$MOCK_STATE/curl"
    grep -q '"pin":"1234"' "$MOCK_STATE/curl"
    grep -q '"name":"handheld-0"' "$MOCK_STATE/curl"
    ! SSH_CONNECTION= rd.sh pair 1234 handheld-0

    touch "$out"
  ''
