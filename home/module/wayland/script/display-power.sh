#!/bin/sh
# Turn the displays on or off, whichever compositor runs. Usage: display-power on|off
case "$1" in
on | off) ;;
*)
  printf 'Usage: display-power on|off\n' >&2
  exit 2
  ;;
esac
case "${XDG_CURRENT_DESKTOP:-}" in
*niri*) exec niri msg action "power-$1-monitors" ;;
*) exec hyprctl dispatch dpms "$1" ;;
esac
