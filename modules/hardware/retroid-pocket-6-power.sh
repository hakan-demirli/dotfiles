#!/usr/bin/env bash
set -u
set -o pipefail

CPUFREQ=/sys/devices/system/cpu/cpufreq
DEVFREQ=/sys/class/devfreq
LEDS=/sys/class/leds
HWMON=/sys/class/hwmon
THERMAL=/sys/class/thermal
FAN_BASELINE=/run/power-profile/fan-trips
FAN_COOLING_DEVICE=pwm-fan
TRIP_MARGIN=5000

write_to() {
  local path=$1 val=$2 actual
  [ -e "$path" ] || {
    echo "  FAIL $path: missing"
    return 1
  }
  if printf '%s\n' "$val" > "$path" 2> /dev/null; then
    actual=$(cat "$path" 2> /dev/null)
    if [ "$actual" = "$val" ]; then
      echo "  ok   $path = $val"
      return 0
    fi
    echo "  FAIL $path: wrote '$val' reads '$actual'"
  else
    echo "  FAIL $path: write rejected"
  fi
  return 1
}

gpu_devfreq() {
  local path
  for path in "$DEVFREQ"/*.gpu; do
    [ -d "$path" ] || continue
    printf '%s\n' "$path"
    return 0
  done
  return 1
}

pick_frequency() {
  local percent=$1 list=$2 freq max=0 target best=0
  for freq in $list; do
    ((freq > max)) && max=$freq
  done
  ((max > 0)) || return 1
  target=$((max * percent / 100))
  for freq in $list; do
    ((freq <= target && freq > best)) && best=$freq
  done
  ((best > 0)) || best=$max
  printf '%s\n' "$best"
}

cap_cpus() {
  local percent=$1 policy available freq fail=0
  for policy in "$CPUFREQ"/policy*; do
    [ -d "$policy" ] || continue
    available=$(cat "$policy/scaling_available_frequencies" 2> /dev/null) || {
      echo "  FAIL $policy: no available frequencies"
      fail=1
      continue
    }
    freq=$(pick_frequency "$percent" "$available") || {
      fail=1
      continue
    }
    write_to "$policy/scaling_max_freq" "$freq" || fail=1
  done
  return "$fail"
}

cap_gpu() {
  local percent=$1 gpu available freq
  gpu=$(gpu_devfreq) || {
    echo "  FAIL GPU devfreq: missing"
    return 1
  }
  available=$(cat "$gpu/available_frequencies" 2> /dev/null) || {
    echo "  FAIL $gpu: no available frequencies"
    return 1
  }
  freq=$(pick_frequency "$percent" "$available") || return 1
  write_to "$gpu/max_freq" "$freq"
}

fan_trips() {
  local zone link type index
  for zone in "$THERMAL"/thermal_zone*; do
    for link in "$zone"/cdev[0-9]*; do
      [ -L "$link" ] || continue
      IFS= read -r type 2> /dev/null < "$link/type" || continue
      [ "$type" = "$FAN_COOLING_DEVICE" ] || continue
      IFS= read -r index 2> /dev/null < "${link}_trip_point" || continue
      printf '%s %s\n' "${zone##*/}" "$index"
    done
  done | sort -u
}

fan_baseline() {
  local baseline='' staged zone index temp
  if [ -s "$FAN_BASELINE" ]; then
    cat "$FAN_BASELINE"
    return 0
  fi
  while read -r zone index; do
    IFS= read -r temp < "$THERMAL/$zone/trip_point_${index}_temp" || return 1
    baseline+="$zone $index $temp"$'\n'
  done < <(fan_trips)
  if [ -z "$baseline" ]; then
    echo "  FAIL no thermal trip drives the $FAN_COOLING_DEVICE cooling device" >&2
    return 1
  fi
  staged=$(mktemp "${FAN_BASELINE%/*}/.fan-trips.XXXXXX") || return 1
  if ! printf '%s' "$baseline" > "$staged" || ! mv -f "$staged" "$FAN_BASELINE"; then
    rm -f "$staged"
    return 1
  fi
  printf '%s' "$baseline"
}

trip_ceiling() {
  local zone=$1 type ceiling='' temp
  for type in "$THERMAL/$zone"/trip_point_*_type; do
    case "$(cat "$type" 2> /dev/null)" in
      hot | critical) ;;
      *) continue ;;
    esac
    IFS= read -r temp < "${type%_type}_temp" || continue
    if [ -z "$ceiling" ] || ((temp < ceiling)); then
      ceiling=$temp
    fi
  done
  printf '%s\n' "${ceiling:-}"
}

plan_fan_trips() {
  local offset=$1 baseline zone index temp target ceiling fail=0
  baseline=$(fan_baseline) || return 1
  while read -r zone index temp; do
    target=$((temp + offset))
    ceiling=$(trip_ceiling "$zone")
    if [ -n "$ceiling" ] && ((target > ceiling - TRIP_MARGIN)); then
      echo "  FAIL $zone trip $index: $target is within $TRIP_MARGIN of the $ceiling trip" >&2
      fail=1
      continue
    fi
    printf '%s %s\n' "$THERMAL/$zone/trip_point_${index}_temp" "$target"
  done <<< "$baseline"
  return "$fail"
}

write_fan_trips() {
  local path target fail=0
  while read -r path target; do
    write_to "$path" "$target" || fail=1
  done <<< "$1"
  return "$fail"
}

apply() {
  local mode=$1 percent=$2 fan_offset=$3 trips fail=0
  echo "==> $mode: CPU and GPU capped at ${percent}% of their highest frequency," \
    "fan trips moved by $((fan_offset / 1000)) C"
  trips=$(plan_fan_trips "$fan_offset") || return 1
  cap_cpus "$percent" || fail=1
  cap_gpu "$percent" || fail=1
  write_fan_trips "$trips" || fail=1
  return "$fail"
}

cmd_apply() {
  case "${1:-}" in
    turbo) apply turbo 100 -10000 ;;
    balanced) apply balanced 75 0 ;;
    silent) apply silent 50 10000 ;;
    *)
      echo "unknown mode: ${1:-}" >&2
      return 2
      ;;
  esac
}

read_fan_rpm() {
  local path name rpm
  for path in "$HWMON"/hwmon*; do
    IFS= read -r name 2> /dev/null < "$path/name" || continue
    [ "$name" = pwmfan ] || continue
    IFS= read -r rpm 2> /dev/null < "$path/fan1_input" || continue
    case "$rpm" in
      "" | *[!0-9]*) continue ;;
    esac
    printf '%s\n' "$rpm"
    return 0
  done
  return 1
}

cmd_status() {
  local policy gpu
  for policy in "$CPUFREQ"/policy*; do
    [ -d "$policy" ] || continue
    printf 'CPU %-17s: %s / %s kHz\n' "${policy##*/}" \
      "$(cat "$policy/scaling_max_freq" 2> /dev/null)" \
      "$(cat "$policy/cpuinfo_max_freq" 2> /dev/null)"
  done
  if gpu=$(gpu_devfreq); then
    printf 'GPU max frequency    : %s Hz\n' "$(cat "$gpu/max_freq" 2> /dev/null)"
  fi
  echo "Fan rpm              : $(read_fan_rpm || echo "?")"
  echo "Fan trip offset      : $(fan_trip_offset || echo "stock")"
}

fan_trip_offset() {
  local zone index temp current
  [ -s "$FAN_BASELINE" ] || return 1
  read -r zone index temp < "$FAN_BASELINE" || return 1
  IFS= read -r current < "$THERMAL/$zone/trip_point_${index}_temp" || return 1
  printf '%+d C\n' "$(((current - temp) / 1000))"
}

joystick_leds() {
  local path
  for path in "$LEDS"/rgb:joystick-*; do
    [ -d "$path" ] && printf '%s\n' "$path"
  done
}

cmd_leds() {
  local color=${1:-} led max red green blue fail=0 found=0
  (($# == 1)) || color=
  case "$color" in
    off) ;;
    [0-9a-fA-F][0-9a-fA-F][0-9a-fA-F][0-9a-fA-F][0-9a-fA-F][0-9a-fA-F]) ;;
    *)
      echo "usage: leds {off|RRGGBB}" >&2
      return 2
      ;;
  esac
  while IFS= read -r led; do
    found=1
    if [ "$color" = off ]; then
      write_to "$led/brightness" 0 || fail=1
      continue
    fi
    max=$(cat "$led/max_brightness" 2> /dev/null) || {
      echo "  FAIL $led: no max_brightness"
      fail=1
      continue
    }
    red=$((16#${color:0:2} * max / 255))
    green=$((16#${color:2:2} * max / 255))
    blue=$((16#${color:4:2} * max / 255))
    write_to "$led/multi_intensity" "$red $green $blue" || fail=1
    write_to "$led/brightness" "$max" || fail=1
  done < <(joystick_leds)
  if ((found == 0)); then
    echo "  FAIL no joystick LEDs under $LEDS"
    return 1
  fi
  return "$fail"
}

cmd_run() {
  local command=${1:-}
  shift || true
  case "$command" in
    leds) cmd_leds "$@" ;;
    *)
      echo "unknown command: $command" >&2
      return 2
      ;;
  esac
}

cmd_help() {
  cat << 'EOF'
Board: Retroid Pocket 6 (QCS8550)
The kernel drives the fan from its thermal trips. A profile moves the trips.

  turbo                 CPU clusters and GPU at their highest frequency,
                        fan trips 10 C lower
  balanced              CPU clusters and GPU capped at 75%, stock fan trips
  silent                CPU clusters and GPU capped at 50%,
                        fan trips 10 C higher
  leds off     [sudo]   switch the joystick LEDs off
  leds RRGGBB  [sudo]   light the joystick LEDs in one colour
EOF
}

case "${1:-}" in
  apply) cmd_apply "${2:-}" ;;
  status) cmd_status ;;
  rpm) read_fan_rpm ;;
  commands) printf '%s\n' leds ;;
  run)
    shift
    cmd_run "$@"
    ;;
  help) cmd_help ;;
  *)
    echo "usage: ${0##*/} {apply MODE|status|rpm|commands|run COMMAND...|help}" >&2
    exit 2
    ;;
esac
