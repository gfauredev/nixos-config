#!/bin/sh
# Open a terminal window, in the directory given as first argument if any (else the current one),
# running the remaining arguments as a command if any

if [ "$#" -gt 0 ] && [ -d "$1" ]; then # If the first argument is a directory,
  cd "$1" || exit                      # open our terminal in it
  shift                                # The second argument becomes the first
fi

# Single-instance terminals (e.g. Ghostty daemon) ignore the caller's cwd, pass it explicitly
cwd_arg=""
if [ -n "${TERM_CWD:-}" ]; then
  cwd_arg="${TERM_CWD}=${PWD}"
fi

if [ -n "${TERM_NEW_WINDOW:-}" ]; then
  # IPC to an already running (or D-Bus activated) instance, runs in its own unit: no uwsm wrapping
  # shellcheck disable=SC2086 # TERM_NEW_WINDOW is a command line to split (e.g. "ghostty +new-window")
  set -- $TERM_NEW_WINDOW ${cwd_arg:+"$cwd_arg"} ${1:+"${TERM_EXEC:--e}"} "$@"
  printf 'Running: %s &\n' "$*"
  nohup "$@" </dev/null >/dev/null 2>&1 &
  exit 0
fi

cmd=""
if [ -n "${TERMINAL:-}" ] && command -v "$TERMINAL" >/dev/null 2>&1; then
  cmd="$TERMINAL"
elif [ -n "${TERM_PROGRAM:-}" ] && command -v "$TERM_PROGRAM" >/dev/null 2>&1; then
  cmd="$TERM_PROGRAM"
else
  echo "smart-terminal: no terminal emulator found" >&2
  exit 1
fi

set -- "$cmd" ${cwd_arg:+"$cwd_arg"} ${1:+"${TERM_EXEC:--e}"} "$@"
if command -v uwsm-app >/dev/null 2>&1; then
  set -- uwsm-app -- "$@"
elif command -v uwsm >/dev/null 2>&1; then
  set -- uwsm app -- "$@"
fi
printf 'Running: %s &\n' "$*"
nohup "$@" </dev/null >/dev/null 2>&1 &
