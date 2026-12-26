#!/usr/bin/env bash
set -euo pipefail

# Runs a game with its newest saves, and shares its saves when it ends.
#
# A PC game is the program in whose folder this runs. It gets a place in that
# folder for what it writes. Outside such a folder, the program runs as it is.
# An emulator has the saves of all games of its platform.

kind=native
case ${1:-} in
  --windows)
    kind=windows
    shift
    ;;
  --emulator)
    kind=emulator
    platform=${2:-}
    shift $(($# > 1 ? 2 : 1))
    ;;
esac
if (($# == 0)); then
  echo "Usage: game-run [--windows | --emulator PLATFORM] PROGRAM [ARGUMENT...]" >&2
  exit 2
fi

if [[ $kind == emulator ]]; then
  folder="${XDG_RUNTIME_DIR:-/run/user/$(id -u)}/game-saves/$platform"
  mkdir -p "$folder"
elif [[ $(pwd -P)/ =~ ^(.*/Games/pc/[^/]+)/ ]]; then
  folder=${BASH_REMATCH[1]}
  # The shell and the home screen would each give a game another place.
  if [[ $kind == windows ]]; then
    export WINEPREFIX="$folder/prefix"
  else
    export XDG_CONFIG_HOME="$folder/home/config" XDG_DATA_HOME="$folder/home/data"
    mkdir -p "$XDG_CONFIG_HOME" "$XDG_DATA_HOME"
  fi
else
  exec "$@"
fi

# Without a network, a game starts with the saves that are on this device.
timeout 15 systemctl --user start game-saves.service &> /dev/null || true

# The service does not touch the saves while this folder has a lock. The game
# keeps the lock when this program is killed.
exec {lock}< "$folder"
flock --shared --timeout 10 "$lock" || true

status=0
"$@" || status=$?

exec {lock}<&-
systemctl --user start --no-block game-saves.service &> /dev/null || true
exit "$status"
