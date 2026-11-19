#!/bin/sh

cmd=""
if [ -n "${TERMINAL:-}" ] && command -v "$TERMINAL" >/dev/null 2>&1; then
  cmd="$TERMINAL"
elif [ -n "${TERM_PROGRAM:-}" ] && command -v "$TERM_PROGRAM" >/dev/null 2>&1; then
  cmd="$TERM_PROGRAM"
else
  echo "smart-terminal: no terminal emulator found" >&2
  exit 1
fi

if [ "$#" -gt 0 ] && [ -d "$1" ]; then # If the first argument is a directory,
  cd "$1" || exit                      # open our terminal in it
  shift                                # The second argument becomes the first
fi

if [ "$#" -gt 0 ]; then
  printf 'Running: nohup %s %s %s &\n' "$cmd" "${TERM_EXEC:--e}" "$*"
  nohup "$cmd" "${TERM_EXEC:--e}" "$@" >/dev/null 2>&1 &
else
  printf 'Running: nohup %s &\n' "$cmd"
  nohup "$cmd" >/dev/null 2>&1 &
fi
