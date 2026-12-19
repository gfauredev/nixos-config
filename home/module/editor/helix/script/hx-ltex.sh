#!/bin/sh
# Toggle LTeX+ grammar checking for the current Git repository: hx-ltex [on|off|toggle]
action="${1:-toggle}"
root=$(git rev-parse --show-toplevel 2>/dev/null || pwd)
marker="$root/.ltex.ignore"
case "$action" in
on | start | enable)
  : > "$marker"
  # TODO Kill harper
  printf 'LTeX+ enabled (%s)\n' "$marker"
  ;;
off | stop | disable)
  rm -f "$marker" .ltex.ignore
  printf 'LTeX+ disabled (%s)\n' "$marker"
  ;;
toggle)
  if [ -e "$marker" ] || [ -e .ltex.ignore ]; then
    rm -f "$marker" .ltex.ignore
    printf 'LTeX+ disabled (%s)\n' "$marker"
  else
    : > "$marker"
    # TODO Kill harper
    printf 'LTeX+ enabled (%s)\n' "$marker"
  fi
  ;;
*)
  printf 'Usage: hx-ltex [on|off|toggle]\n' >&2
  exit 2
  ;;
esac
