#!/bin/sh
# Start, stop or query an on-demand group of system services through its user session unit: CMD [on|off|status]
# Expects CMD_NAME, SESSION_UNIT (user unit) & SYSTEM_UNITS (space-separated system units)
case "${1:-on}" in
on | start)
  exec systemctl --user start "$SESSION_UNIT"
  ;;
off | stop)
  exec systemctl --user stop "$SESSION_UNIT"
  ;;
status)
  systemctl --user is-active "$SESSION_UNIT" || true
  # shellcheck disable=SC2086 # Space-separated unit names
  systemctl is-active $SYSTEM_UNITS || true
  ;;
*)
  printf 'Usage: %s [on|off|status]\n' "$CMD_NAME" >&2
  exit 2
  ;;
esac
