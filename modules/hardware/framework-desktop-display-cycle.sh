#!/usr/bin/env bash
set -u
set -o pipefail

DRM=/sys/class/drm
DEBUG=/sys/kernel/debug/dri
ENABLE_TRIES=20
HOLD_SECONDS=3

card=${1:?usage: display-cycle CARD}
output=

for connector in "$DRM/$card"-*; do
  if [ "$(cat "$connector/status")" = connected ]; then
    echo "${connector##*/} has a display, nothing to do"
    exit 0
  fi
  case "$connector" in
    *-HDMI-A-*) output=${output:-$connector} ;;
  esac
done

[ -n "$output" ] || {
  echo "$card has no HDMI output" >&2
  exit 1
}

name=${output##*/}
trigger=$DEBUG/$(basename "$(readlink -f "$DRM/$card/device")")/${name#"$card"-}/trigger_hotplug

echo on > "$output/status"
echo 1 > "$trigger"

state=
for ((i = 0; i < ENABLE_TRIES; i++)); do
  state=$(cat "$output/enabled")
  [ "$state" = enabled ] && break
  sleep 0.5
done
sleep "$HOLD_SECONDS"

echo detect > "$output/status"
echo 0 > "$trigger"

[ "$state" = enabled ] || {
  echo "$name did not become enabled" >&2
  exit 1
}
echo "$name was enabled once"
