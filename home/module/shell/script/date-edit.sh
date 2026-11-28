#!/bin/sh
set -eu
if [ "$#" -eq 0 ]; then
  printf 'Usage: %s <filename>\n' "$(basename "$0")" >&2
  exit 2
fi
# Edit file with default text editor prepending the ISO date
exec "${EDITOR:-hx}" "$(date -I).$*"
