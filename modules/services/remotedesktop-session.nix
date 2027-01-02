{
  config,
  inputs,
  lib,
  pkgs,
  owner,
  ...
}:
let
  cfg = config.services.remotedesktop;
  enabled = cfg.mode != "off";
  headless = cfg.mode == "headless";

  user = owner.username;
  uid = toString owner.uid;

  virtualOutput = cfg.connector == null;
  hyprlandConfPath =
    if virtualOutput then
      pkgs.writeText "headless.lua" ''
        hl.monitor({ output = "HEADLESS-1", mode = "${toString cfg.resolution}", position = "0x0", scale = 1 })
        hl.config({
          ecosystem = { no_update_news = true, no_donation_nag = true },
          -- The pointer shows only while the mouse of the client moves it.
          cursor = { inactive_timeout = 3 },
          -- The unit of the session restarts it, so it runs without the watchdog of start-hyprland.
          misc = { disable_hyprland_logo = true, disable_splash_rendering = true, disable_watchdog_warning = true },
        })
        hl.window_rule({ name = "fullscreen", match = { class = ".*" }, fullscreen = true })
      ''
    else
      "/home/${user}/.config/hypr/headless.conf";

  rdStartScript = pkgs.writeShellScript "remotedesktop-session" ''
    set -u
    export XDG_RUNTIME_DIR="/run/user/${uid}"
    export XDG_SESSION_TYPE=wayland
    export PULSE_SERVER=unix:$XDG_RUNTIME_DIR/pulse/native
    export PULSE_COOKIE=$HOME/.config/pulse/cookie
    export DBUS_SESSION_BUS_ADDRESS=unix:path=$XDG_RUNTIME_DIR/bus
    export PATH=${config.security.wrapperDir}:/run/current-system/sw/bin

    if [ ! -r ${hyprlandConfPath} ]; then
      echo "remotedesktop-session: missing ${hyprlandConfPath}" >&2
      exit 1
    fi
    # A virtual output has no desktop to stream, only the games.
    ${rd}/bin/rd.sh apps ${lib.optionalString (!virtualOutput) "desktop"}

    SUN_PID=
    cleanup() {
      kill $SUN_PID $HYPR_PID 2>/dev/null || true
      wait $SUN_PID $HYPR_PID 2>/dev/null || true
      # A Hyprland that crashed leaves these active. rd.sh then takes the session
      # for a desktop, and starts a Sunshine that finds no screen.
      systemctl --user stop hyprland-session.target graphical-session.target 2>/dev/null || true
    }
    trap cleanup EXIT
    trap "exit 0" TERM INT

    started=$XDG_RUNTIME_DIR/remotedesktop-started
    instance=$XDG_RUNTIME_DIR/remotedesktop-instance
    rm -f "$instance"
    touch "$started"
    ${config.programs.hyprland.package}/bin/Hyprland -c ${hyprlandConfPath} &
    HYPR_PID=$!

    socket=
    for _ in $(seq 1 30); do
      socket=$(find "$XDG_RUNTIME_DIR/hypr" -mindepth 2 -maxdepth 2 -name .socket.sock -newer "$started" 2>/dev/null | head -1)
      [ -n "$socket" ] && break
      sleep 0.5
    done
    sleep 1

    WAYLAND_DISPLAY=$(ls "$XDG_RUNTIME_DIR/wayland-"* 2>/dev/null | head -1 | xargs -r basename || echo "wayland-1")
    export WAYLAND_DISPLAY
    ${lib.optionalString virtualOutput ''
      HYPRLAND_INSTANCE_SIGNATURE=$(basename "$(dirname "$socket")")
      export HYPRLAND_INSTANCE_SIGNATURE
      ${config.programs.hyprland.package}/bin/hyprctl output create headless HEADLESS-1 > /dev/null
      echo "$HYPRLAND_INSTANCE_SIGNATURE" > "$instance"

      # The games that Sunshine launches need the DISPLAY of XWayland, which
      # only Hyprland knows. Sunshine itself stays a child of this session, so
      # it stops with it.
      display=$XDG_RUNTIME_DIR/remotedesktop-display
      rm -f "$display"
      for _ in $(seq 1 20); do
        ${config.programs.hyprland.package}/bin/hyprctl dispatch "hl.dsp.exec_cmd(\"printenv DISPLAY > $display\")" > /dev/null
        sleep 0.25
        [ -s "$display" ] && break
      done
      DISPLAY=$(cat "$display" 2>/dev/null || true)
      export DISPLAY
    ''}
    ${config.security.wrapperDir}/sunshine &
    SUN_PID=$!

    wait $HYPR_PID
  '';
  rd = pkgs.writeShellApplication {
    name = "rd.sh";
    runtimeInputs = with pkgs; [
      coreutils
      curl
      gawk
      jq
      mangohud
      tailscale
    ];
    text = builtins.readFile ./remotedesktop-cli.sh;
  };
  streamPower = pkgs.writeShellApplication {
    name = "stream-power";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.jq
      "/run/current-system/sw"
    ];
    text = ''
      before=/run/power-profile/before-stream
      now=$(power-profile json | jq -r .profile)
      case "$1:$now" in
        start:*)
          echo "$now" > "$before"
          power-profile turbo
          ;;
        stop:turbo)
          case "$(cat "$before")" in
            turbo) ;;
            silent) power-profile silent ;;
            *) power-profile balanced ;;
          esac
          ;;
      esac
    '';
  };
  mkRdCommand =
    name: command:
    pkgs.writeShellScriptBin name ''
      exec ${rd}/bin/rd.sh ${command} "$@"
    '';
in
{
  imports = [ ./hyprland.nix ];

  config = lib.mkMerge [
    (lib.mkIf enabled {
      nixpkgs.overlays = [
        (final: prev: {
          mangohud = inputs.self.lib.newerMangohud {
            inherit (final) lib;
            pkgs = final;
          } prev.mangohud;
        })
      ];

      environment.systemPackages = [
        rd
        (mkRdCommand "rd-start.sh" "start")
        (mkRdCommand "rd-stop.sh" "stop")
        (mkRdCommand "rd-status.sh" "status")
        (mkRdCommand "rd-pair.sh" "pair")
        (mkRdCommand "rd-games.sh" "games")
        (mkRdCommand "rd-hud.sh" "hud")
        (mkRdCommand "rd-rate.sh" "rate")
      ];

      # Sunshine makes the keyboard, the mouse and the gamepads of the client
      # with uinput. Without them, a stream has a picture but no controls.
      hardware.uinput.enable = true;
      users.users.${user}.extraGroups = [ "uinput" ];
    })

    # Sunshine of the desktop session streams the desktop and the games.
    (lib.mkIf (enabled && !headless) {
      systemd.user.services.sunshine.serviceConfig.ExecStartPre = "${rd}/bin/rd.sh apps desktop";
    })

    (lib.mkIf headless {
      programs = {
        hyprland = {
          enable = true;
          withUWSM = true;
        };
        xwayland.defaultFontPath = "";
      };

      systemd.tmpfiles.rules = [
        "x /tmp/.X11-unix"
        "x /tmp/.X11-unix/*"
      ];

      environment.systemPackages = with pkgs; [
        kitty
        foot
      ];

      services.pipewire = {
        enable = true;
        pulse.enable = true;
      };

      security.rtkit.enable = true;

      services.remotedesktop.sessionExecStart = rdStartScript;
      systemd.services.remotedesktop = {
        # Each stream starts the session, so a new version waits for the next
        # one. A deploy does not end the game of a stream that runs.
        restartIfChanged = false;
        serviceConfig = {
          # A stream runs in turbo, and then the mode from before it comes back.
          ExecStartPre = "-+${lib.getExe streamPower} start";
          ExecStopPost = "-+${lib.getExe streamPower} stop";
          SupplementaryGroups = [ "uinput" ];
        };
      };
    })
  ];
}
