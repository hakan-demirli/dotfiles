{
  config,
  lib,
  pkgs,
  host ? null,
  cluster ? null,
  ...
}:
let
  cfg = config.services.remotedesktop;
  sunshineLabel = if host == null then "false" else (host.labels.sunshine or "false");
  effectiveMode = if cfg.modeOverride != null then cfg.modeOverride else sunshineLabel;
  enabled = effectiveMode == "true" || effectiveMode == "headless";
  headless = effectiveMode == "headless";

  owner = if host == null then null else (host.ownership.owner or null);
  ownerUser = if owner == null || cluster == null then null else (cluster.users.${owner} or null);
  primaryAccount = if ownerUser == null then null else ownerUser.system_account;
  user = if primaryAccount == null then "REMOTEDESKTOP_USER_UNSET" else primaryAccount.username;
  uid = toString (if primaryAccount == null then 1000 else primaryAccount.uid);

  virtualOutput = cfg.connector == null;
  hyprlandConfPath =
    if virtualOutput then
      pkgs.writeText "headless.lua" ''
        hl.monitor({ output = "HEADLESS-1", mode = "${toString cfg.resolution}", position = "0x0", scale = 1 })
        hl.config({
          ecosystem = { no_update_news = true, no_donation_nag = true },
          misc = { disable_hyprland_logo = true, disable_splash_rendering = true },
        })
        hl.window_rule({ name = "fullscreen", match = { class = ".*" }, fullscreen = true })
      ''
    else
      "/home/${user}/.config/hypr/headless.conf";

  # Each ~/Desktop/Games/<Title>/<Title>.sh becomes a Sunshine app. Sunshine
  # splits the command line, so the scripts run through links without spaces.
  writeSunshineApps = pkgs.writeShellScript "remotedesktop-sunshine-apps" ''
    set -u
    games=$HOME/Desktop/Games
    links=$XDG_RUNTIME_DIR/remotedesktop-games
    rm -rf "$links"
    mkdir -p "$links" "$HOME/.config/sunshine"
    apps='[{"name": "Desktop", "image-path": "desktop.png"}]'
    index=0
    for dir in "$games"/*/; do
      dir=''${dir%/}
      title=''${dir##*/}
      [ -f "$dir/$title.sh" ] || continue
      index=$((index + 1))
      ln -s "$dir/$title.sh" "$links/$index.sh"
      apps=$(${lib.getExe pkgs.jq} -c --arg name "$title" --arg cmd "${pkgs.bash}/bin/bash $links/$index.sh" --arg dir "$dir" \
        '. + [{name: $name, cmd: $cmd, "working-dir": $dir}]' <<< "$apps")
    done
    ${lib.getExe pkgs.jq} -n --argjson apps "$apps" '{env: {}, apps: $apps}' > "$HOME/.config/sunshine/apps.json"
  '';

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
    ${lib.optionalString virtualOutput writeSunshineApps}

    SUN_PID=
    cleanup() {
      kill $SUN_PID $HYPR_PID 2>/dev/null || true
      wait $SUN_PID $HYPR_PID 2>/dev/null || true
    }
    trap cleanup EXIT
    trap "exit 0" TERM INT

    started=$XDG_RUNTIME_DIR/remotedesktop-started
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
      tailscale
    ];
    text = builtins.readFile ./remotedesktop-cli.sh;
  };
  mkRdCommand =
    name: command:
    pkgs.writeShellScriptBin name ''
      exec ${rd}/bin/rd.sh ${command} "$@"
    '';
in
{
  config = lib.mkMerge [
    (lib.mkIf enabled {
      environment.systemPackages = [
        rd
        (mkRdCommand "rd-start.sh" "start")
        (mkRdCommand "rd-stop.sh" "stop")
        (mkRdCommand "rd-status.sh" "status")
        (mkRdCommand "rd-pair.sh" "pair")
      ];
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
    })
  ];
}
