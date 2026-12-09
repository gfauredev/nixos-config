#!/bin/sh
set -eu

sig=$(hyprctl instances | awk '/^instance / { gsub(":", "", $2); print $2; exit }')
if [ -z "$sig" ]; then
  printf 'hyprunlock: no running Hyprland instance found\n' >&2
  exit 1
fi

trap 'hyprctl -i "$sig" keyword misc:allow_session_lock_restore 0 >/dev/null 2>&1 || true' EXIT
hyprctl -i "$sig" keyword misc:allow_session_lock_restore 1
hyprctl -i "$sig" dispatch exec hyprlock
sleep 2
