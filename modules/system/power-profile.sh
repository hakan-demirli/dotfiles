#!/usr/bin/env bash
set -u
set -o pipefail

BACKEND=${POWER_PROFILE_BACKEND:?internal error: POWER_PROFILE_BACKEND unset}
LOCK_FILE=/run/power-profile/lock
STATE_FILE=/run/power-profile/state
SUDO=/run/wrappers/bin/sudo
THERMAL=/sys/class/thermal
POWER_SUPPLY=/sys/class/power_supply

need_root() {
  local self
  [ "$(id -u)" -eq 0 ] && return 0
  self=$(readlink -f "$0") || exit 1
  [ -x "$SUDO" ] || {
    echo "sudo wrapper not found at $SUDO" >&2
    exit 1
  }
  exec "$SUDO" -- "$self" "$@"
}

acquire_lock() {
  mkdir -p "${LOCK_FILE%/*}"
  exec 9> "$LOCK_FILE"
  flock -x 9
}

publish_state() {
  local mode=$1 staged
  staged=$(mktemp "${STATE_FILE%/*}/.state.XXXXXX") || return 1
  if ! printf '%s\n' "$mode" > "$staged" || ! chmod 0644 "$staged" || ! mv -f "$staged" "$STATE_FILE"; then
    rm -f "$staged"
    return 1
  fi
}

read_applied_mode() {
  local mode
  if [ ! -e "$STATE_FILE" ]; then
    printf '%s' stock
    return 0
  fi
  if [ -r "$STATE_FILE" ] && IFS= read -r mode < "$STATE_FILE"; then
    case "$mode" in
      turbo | balanced | silent)
        printf '%s' "$mode"
        return 0
        ;;
    esac
  fi
  printf '%s' unknown
}

mode_label() {
  case "$1" in
    stock) printf '%s' Stock ;;
    turbo) printf '%s' Turbo ;;
    balanced) printf '%s' Balanced ;;
    silent) printf '%s' Silent ;;
    *) printf '%s' Unknown ;;
  esac
}

read_hottest_zone() {
  local zone temp type hottest=0 hottest_type=
  for zone in "$THERMAL"/thermal_zone*; do
    IFS= read -r temp 2> /dev/null < "$zone/temp" || continue
    [[ $temp =~ ^[0-9]+$ ]] || continue
    IFS= read -r type 2> /dev/null < "$zone/type" || continue
    if ((temp > hottest)); then
      hottest=$temp
      hottest_type=$type
    fi
  done
  ((hottest > 0)) || return 1
  printf '%s %s\n' "$((hottest / 1000))" "$hottest_type"
}

charge_limit_battery() {
  local supply type scope
  for supply in "$POWER_SUPPLY"/*; do
    IFS= read -r type 2> /dev/null < "$supply/type" || continue
    [ "$type" = Battery ] || continue
    if IFS= read -r scope 2> /dev/null < "$supply/scope" && [ "$scope" = Device ]; then
      continue
    fi
    [ -e "$supply/charge_control_end_threshold" ] || continue
    printf '%s' "$supply"
    return 0
  done
  return 1
}

print_status() {
  local temp type battery limit
  echo "Last applied profile : $(read_applied_mode)"
  if read -r temp type < <(read_hottest_zone); then
    echo "Hottest zone         : $temp C ($type)"
  fi
  if battery=$(charge_limit_battery) && IFS= read -r limit < "$battery/charge_control_end_threshold"; then
    echo "Charge limit         : $limit% (${battery##*/})"
  fi
  "$BACKEND" status
}

read_rpm() {
  local rpm
  if rpm=$("$BACKEND" rpm 2> /dev/null) && [[ $rpm =~ ^[0-9]+$ ]]; then
    printf '%s' "$rpm"
  fi
}

read_board_commands() {
  local name first=1
  printf '['
  while IFS= read -r name; do
    [[ $name =~ ^[a-z][a-z0-9-]*$ ]] || continue
    ((first)) || printf ','
    printf '"%s"' "$name"
    first=0
  done < <(
    "$BACKEND" commands 2> /dev/null
    charge_limit_battery > /dev/null && echo charge-limit
  )
  printf ']'
}

read_board_state() {
  local state
  if state=$(POWER_PROFILE_MODE=$(read_applied_mode) "$BACKEND" state 2> /dev/null) \
    && [[ $state == \{*\} && $state != *$'\n'* ]]; then
    printf '%s' "$state"
  else
    printf '{}'
  fi
}

cmd_json() {
  local rpm temp _
  rpm=$(read_rpm)
  read -r temp _ < <(read_hottest_zone)
  printf '{"profile":"%s","rpm":%s,"temperature":%s,"commands":%s,"board":%s}\n' \
    "$(read_applied_mode)" "${rpm:-null}" "${temp:-null}" "$(read_board_commands)" \
    "$(read_board_state)"
}

cmd_waybar() {
  local mode rpm
  mode=$(read_applied_mode)
  rpm=$(read_rpm)
  printf '{"text":"󰈐","class":"%s","tooltip":"Power profile: %s\\nFan: %s RPM"}\n' \
    "$mode" "$(mode_label "$mode")" "${rpm:-unknown}"
}

cmd_status() {
  need_root status
  acquire_lock
  print_status
}

cmd_apply() {
  local mode=$1 rc=0 output line
  need_root "$mode"
  acquire_lock
  logger -t power-profile -- "applying $mode (caller=${SUDO_USER:-root})" || true
  output=$("$BACKEND" apply "$mode" 2>&1) || rc=$?
  printf '%s\n' "$output"
  if [ "$rc" -ne 0 ]; then
    while IFS= read -r line; do
      if [[ $line == *FAIL* ]]; then
        logger -t power-profile -- "$mode:${line#*FAIL}" || true
      fi
    done <<< "$output"
    logger -t power-profile -- "failed $mode" || true
    echo "Profile application failed. State was not updated." >&2
    return "$rc"
  fi
  publish_state "$mode" || {
    logger -t power-profile -- "applied $mode but failed to publish state" || true
    echo "Profile applied but failed to publish state." >&2
    return 1
  }
  logger -t power-profile -- "applied $mode" || true
  echo
  print_status
}

cmd_charge_limit() {
  local limit=${1:-} battery actual
  (($# == 1)) || limit=
  case "$limit" in
    off) limit=100 ;;
    5[5-9] | [6-9][0-9] | 100) ;;
    *)
      echo "usage: power-profile charge-limit {55..100|off}" >&2
      exit 2
      ;;
  esac
  battery=$(charge_limit_battery) || {
    echo "no battery here has a charge limit" >&2
    exit 1
  }
  need_root charge-limit "$limit"
  acquire_lock
  if ! printf '%s\n' "$limit" > "$battery/charge_control_end_threshold" 2> /dev/null; then
    echo "${battery##*/} rejected the charge limit $limit%" >&2
    exit 1
  fi
  IFS= read -r actual < "$battery/charge_control_end_threshold" || actual=
  if [ "$actual" != "$limit" ]; then
    echo "${battery##*/} reads $actual% after writing $limit%" >&2
    exit 1
  fi
  logger -t power-profile -- "charge limit $limit% on ${battery##*/} (caller=${SUDO_USER:-root})" || true
  echo "Charge limit: $limit% (${battery##*/})"
}

is_board_command() {
  local name found=1
  while IFS= read -r name; do
    [ "$name" = "$1" ] && found=0
  done < <("$BACKEND" commands)
  return "$found"
}

cmd_board() {
  if ! is_board_command "$1"; then
    echo "unknown subcommand: $1" >&2
    cmd_help >&2
    exit 2
  fi
  need_root "$@"
  acquire_lock
  POWER_PROFILE_MODE=$(read_applied_mode) exec "$BACKEND" run "$@"
}

cmd_help() {
  cat << 'EOF'
usage: power-profile {status|json|waybar|turbo|balanced|silent|charge-limit|help|BOARD COMMAND}

Manual override. No daemons, no auto. What you set stays set until next call or reset.

  status     [sudo]   last applied profile and board state
  json                last applied profile (stock before the first one),
                      fan rpm, hottest thermal zone, available commands
                      and board state as JSON
  waybar              last applied profile and fan rpm as waybar JSON
  turbo      [sudo]   maximum performance and cooling
  balanced   [sudo]   board trade-off between turbo and silent
  silent     [sudo]   minimum noise and power
  charge-limit N [sudo]
                      stop charging at N% (55-100), on a battery that
                      supports it; off charges to 100%
  help                this

EOF
  "$BACKEND" help
}

case "${1:-status}" in
  status) cmd_status ;;
  json) cmd_json ;;
  waybar) cmd_waybar ;;
  turbo | t) cmd_apply turbo ;;
  balanced | b) cmd_apply balanced ;;
  silent | s) cmd_apply silent ;;
  help | -h | --help) cmd_help ;;
  charge-limit) cmd_charge_limit "${@:2}" ;;
  *) cmd_board "$@" ;;
esac
