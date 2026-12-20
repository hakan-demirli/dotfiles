#!/usr/bin/env bash
set -euo pipefail

SUNSHINE_USER_UNIT="sunshine"
HEADLESS_SYSTEM_UNIT="remotedesktop"
SUNSHINE_PORT="${SUNSHINE_PORT:-47989}"
SUNSHINE_API="${SUNSHINE_API:-https://localhost:47990/api}"
SYSTEMCTL="${SYSTEMCTL:-/run/current-system/sw/bin/systemctl}"
SUDO="${SUDO:-/run/wrappers/bin/sudo}"

headless_active() {
  "$SUDO" -n "$SYSTEMCTL" is-active --quiet "$HEADLESS_SYSTEM_UNIT" 2> /dev/null
}

sunshine_active() {
  "$SYSTEMCTL" --user is-active --quiet "$SUNSHINE_USER_UNIT" 2> /dev/null
}

status() {
  if headless_active; then
    echo "Remote desktop (headless): RUNNING"
  elif sunshine_active; then
    echo "Sunshine (desktop):        RUNNING"
  else
    echo "Remote desktop: STOPPED"
  fi

  if command -v tailscale > /dev/null 2>&1; then
    local ts_ip ts_name
    ts_ip=$(tailscale ip -4 2> /dev/null || true)
    ts_name=$(tailscale status --self=true --peers=false 2> /dev/null | awk '{print $2}' || true)
    if [[ -n $ts_name ]]; then
      echo "Moonlight target: $ts_name"
    fi
    if [[ -n $ts_ip ]]; then
      echo "Moonlight IP:     $ts_ip"
    fi
    echo "Sunshine Web UI:  https://${ts_name:-localhost}:47990"
  else
    local host
    host=$(hostname)
    echo "Moonlight target: $host"
    echo "Sunshine Web UI:  https://$host:47990"
  fi
}

# Waits until Sunshine accepts Moonlight connections.
wait_ready() {
  local _
  for _ in $(seq 1 60); do
    if (exec 3<> "/dev/tcp/127.0.0.1/$SUNSHINE_PORT") 2> /dev/null; then
      return 0
    fi
    sleep 0.5
  done
  echo "Sunshine did not start listening on port $SUNSHINE_PORT." >&2
  return 1
}

start() {
  if headless_active || sunshine_active; then
    echo "Remote desktop is already running."
    wait_ready
    status
    return 0
  fi

  if [[ -n ${WAYLAND_DISPLAY:-} ]] \
    || [[ -n ${HYPRLAND_INSTANCE_SIGNATURE:-} ]] \
    || "$SYSTEMCTL" --user is-active --quiet graphical-session.target 2> /dev/null; then
    echo "Graphical session detected. Starting Sunshine for current display..."
    "$SYSTEMCTL" --user start "$SUNSHINE_USER_UNIT"
    wait_ready
    status
    return 0
  fi

  if "$SUDO" -n "$SYSTEMCTL" cat "$HEADLESS_SYSTEM_UNIT" &> /dev/null; then
    echo "No graphical session. Starting headless Hyprland + Sunshine..."
    "$SUDO" -n "$SYSTEMCTL" start "$HEADLESS_SYSTEM_UNIT"
    wait_ready
    status
    return 0
  fi

  echo "No graphical session and no headless service available."
  echo "Enable services.remotedesktop.headless on this host."
  return 1
}

stop() {
  local stopped=false

  if headless_active; then
    echo "Stopping headless remote desktop..."
    "$SUDO" -n "$SYSTEMCTL" stop "$HEADLESS_SYSTEM_UNIT"
    stopped=true
  fi

  if sunshine_active; then
    echo "Stopping Sunshine..."
    "$SYSTEMCTL" --user stop "$SUNSHINE_USER_UNIT"
    stopped=true
  fi

  if [[ $stopped == true ]]; then
    echo "Remote desktop stopped."
  else
    echo "Remote desktop is not running."
  fi
}

# Accepts the pairing request of the Moonlight client that connected over SSH
# with PIN. The Sunshine web credentials are the account name, as provisioned.
pair() {
  local pin=$1 name=$2 client=${SSH_CONNECTION%% *} auth id _
  auth="$(id -un):$(id -un)"
  if [[ -z $client ]]; then
    echo "pair must run over SSH from the Moonlight client." >&2
    return 2
  fi
  for _ in $(seq 1 30); do
    id=$(curl -fsSk -u "$auth" "$SUNSHINE_API/pin" \
      | jq -r --arg client "$client" 'first(.pairings[] | select(.address == $client) | .id) // empty')
    [[ -n $id ]] && break
    sleep 1
  done
  if [[ -z $id ]]; then
    echo "No pairing request from $client." >&2
    return 1
  fi
  curl -fsSk -u "$auth" -H 'Content-Type: application/json' -X POST "$SUNSHINE_API/pin" \
    -d "$(jq -cn --arg id "$id" --arg pin "$pin" --arg name "$name" '{pairing_id: $id, pin: $pin, name: $name}')" \
    | jq -e '.status == true' > /dev/null
}

case "${1:-status}" in
  start) start ;;
  stop) stop ;;
  status) status ;;
  pair)
    if (($# != 3)); then
      echo "Usage: ${0##*/} pair PIN NAME" >&2
      exit 2
    fi
    pair "$2" "$3"
    ;;
  *)
    echo "Usage: ${0##*/} [start|stop|status|pair PIN NAME]" >&2
    exit 2
    ;;
esac
