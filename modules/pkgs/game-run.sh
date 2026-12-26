#!/usr/bin/env bash
set -euo pipefail

# Runs a program for the game in whose folder it is: with the newest saves of
# the game, and with a place in that folder for what the program writes.
# Outside the folder of a game, the program runs as it is.

windows=false
if [[ ${1:-} == --windows ]]; then
  windows=true
  shift
fi
if (($# == 0)); then
  echo "Usage: game-run [--windows] PROGRAM [ARGUMENT...]" >&2
  exit 2
fi

if [[ ! $(pwd -P)/ =~ ^(.*/Games/pc/[^/]+)/ ]]; then
  exec "$@"
fi
game=${BASH_REMATCH[1]}

# The shell and the home screen would each give a game another place.
if [[ $windows == true ]]; then
  export WINEPREFIX="$game/prefix"
else
  export XDG_CONFIG_HOME="$game/home/config" XDG_DATA_HOME="$game/home/data"
  mkdir -p "$XDG_CONFIG_HOME" "$XDG_DATA_HOME"
fi

# Without a network, a game starts with the saves that are on this device.
timeout 15 systemctl --user start game-saves.service &> /dev/null || true

# The service does not touch a game that has a lock on its folder. The game
# keeps the lock when this program is killed.
exec {lock}< "$game"
flock --shared --timeout 10 "$lock" || true

status=0
"$@" || status=$?

exec {lock}<&-
systemctl --user start --no-block game-saves.service &> /dev/null || true
exit "$status"
