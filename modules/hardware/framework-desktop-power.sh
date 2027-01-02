#!/usr/bin/env bash
set -u
set -o pipefail

PLATFORM_PROFILE=/sys/firmware/acpi/platform_profile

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

cmd_status() {
  echo "Platform profile     : $(cat "$PLATFORM_PROFILE" 2> /dev/null)"
}

apply() {
  local mode=$1 profile=$2
  echo "==> $mode: platform_profile=$profile"
  write_to "$PLATFORM_PROFILE" "$profile"
}

cmd_apply() {
  case "${1:-}" in
    turbo) apply turbo performance ;;
    balanced) apply balanced balanced ;;
    silent) apply silent low-power ;;
    *)
      echo "unknown mode: ${1:-}" >&2
      return 2
      ;;
  esac
}

cmd_help() {
  cat << 'EOF'
Board: Framework Desktop (Ryzen AI Max+ 395)
The firmware sets the power limits of the chip from the platform profile.

  turbo                 platform_profile=performance (120 W, boost to 140 W)
  balanced              platform_profile=balanced (100 W, boost to 115 W), the default
  silent                platform_profile=low-power
EOF
}

case "${1:-}" in
  apply) cmd_apply "${2:-}" ;;
  status) cmd_status ;;
  rpm) exit 1 ;;
  commands) ;;
  run)
    echo "unknown command: ${2:-}" >&2
    exit 2
    ;;
  help) cmd_help ;;
  *)
    echo "usage: ${0##*/} {apply MODE|status|rpm|commands|run COMMAND...|help}" >&2
    exit 2
    ;;
esac
