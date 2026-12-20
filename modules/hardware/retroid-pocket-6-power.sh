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
FAN_MAX_TRIP=0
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
  local fan=$1 baseline zone index temp target ceiling fail=0
  baseline=$(fan_baseline) || return 1
  while read -r zone index temp; do
    case "$fan" in
      auto) target=$temp ;;
      max) target=$FAN_MAX_TRIP ;;
      off)
        ceiling=$(trip_ceiling "$zone")
        if [ -z "$ceiling" ]; then
          echo "  FAIL $zone trip $index: the zone has no hot or critical trip to keep the fan below" >&2
          fail=1
          continue
        fi
        target=$((ceiling - TRIP_MARGIN))
        ((target > temp)) || target=$temp
        ;;
    esac
    printf '%s %s\n' "$THERMAL/$zone/trip_point_${index}_temp" "$target"
  done <<< "$baseline"
  return "$fail"
}

fan_label() {
  case "$1" in
    auto) printf '%s' "fan on the stock temperature curve" ;;
    max) printf '%s' "fan at full speed" ;;
    off) printf '%s' "fan off until a zone comes within $((TRIP_MARGIN / 1000)) C of its hot or critical trip" ;;
  esac
}

write_fan_trips() {
  local path target fail=0
  while read -r path target; do
    write_to "$path" "$target" || fail=1
  done <<< "$1"
  return "$fail"
}

apply() {
  local mode=$1 percent=$2 fan=$3 trips fail=0
  echo "==> $mode: CPU and GPU capped at ${percent}% of their highest frequency," \
    "$(fan_label "$fan")"
  trips=$(plan_fan_trips "$fan") || return 1
  cap_cpus "$percent" || fail=1
  cap_gpu "$percent" || fail=1
  write_fan_trips "$trips" || fail=1
  return "$fail"
}

cmd_apply() {
  case "${1:-}" in
    turbo) apply turbo 100 max ;;
    balanced) apply balanced 75 auto ;;
    silent) apply silent 50 off ;;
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
  echo "Fan mode             : $(fan_mode || echo "custom")"
}

fan_mode() {
  local fan plan path target current matched
  for fan in auto max off; do
    plan=$(plan_fan_trips "$fan" 2> /dev/null) || continue
    matched=1
    while read -r path target; do
      if ! IFS= read -r current < "$path" || [ "$current" != "$target" ]; then
        matched=0
        break
      fi
    done <<< "$plan"
    if ((matched)); then
      printf '%s\n' "$fan"
      return 0
    fi
  done
  return 1
}

joystick_leds() {
  local path
  for path in "$LEDS"/rgb:joystick-*; do
    [ -d "$path" ] && printf '%s\n' "$path"
  done
}

cmd_leds() {
  local color=${1:-} percent=${2:-100} led max red green blue fail=0 found=0
  case "$#:$color" in
    1:off | [12]:[0-9a-fA-F][0-9a-fA-F][0-9a-fA-F][0-9a-fA-F][0-9a-fA-F][0-9a-fA-F]) ;;
    *) color= ;;
  esac
  case "$percent" in
    100 | [1-9][0-9] | [0-9]) ;;
    *) color= ;;
  esac
  if [ -z "$color" ]; then
    echo "usage: leds {off|RRGGBB [0..100]}" >&2
    return 2
  fi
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
    write_to "$led/brightness" "$((max * percent / 100))" || fail=1
  done < <(joystick_leds)
  if ((found == 0)); then
    echo "  FAIL no joystick LEDs under $LEDS"
    return 1
  fi
  return "$fail"
}

cmd_state() {
  local led max brightness red green blue
  IFS= read -r led < <(joystick_leds) || return 1
  IFS= read -r max < "$led/max_brightness" || return 1
  IFS= read -r brightness < "$led/brightness" || return 1
  read -r red green blue < "$led/multi_intensity" || return 1
  ((max > 0)) || return 1
  printf '{"leds":{"color":"%02x%02x%02x","brightness":%d}}\n' \
    "$(((red * 255 + max / 2) / max))" "$(((green * 255 + max / 2) / max))" \
    "$(((blue * 255 + max / 2) / max))" "$(((brightness * 100 + max / 2) / max))"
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
                        fan at full speed
  balanced              CPU clusters and GPU capped at 75%,
                        fan on the stock temperature curve
  silent                CPU clusters and GPU capped at 50%, fan off until
                        a zone comes within 5 C of its hot or critical trip
  leds off     [sudo]   switch the joystick LEDs off
  leds RRGGBB [PERCENT]
               [sudo]   light the joystick LEDs in one colour, at PERCENT
                        (0..100, default 100) of their full brightness
EOF
}

case "${1:-}" in
  apply) cmd_apply "${2:-}" ;;
  status) cmd_status ;;
  state) cmd_state ;;
  rpm) read_fan_rpm ;;
  commands) printf '%s\n' leds ;;
  run)
    shift
    cmd_run "$@"
    ;;
  help) cmd_help ;;
  *)
    echo "usage: ${0##*/} {apply MODE|status|state|rpm|commands|run COMMAND...|help}" >&2
    exit 2
    ;;
esac
