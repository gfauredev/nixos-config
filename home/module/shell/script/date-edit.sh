#!/bin/sh
set -eu
if [ "$#" -eq 0 ]; then
  printf 'Usage: %s <filename>\n' "$(basename "$0")" >&2
  exit 2
fi
# Edit file with default text editor prepending the ISO date to the basename
target="$*"
dir=$(dirname -- "$target")
base=$(basename -- "$target")
if [ "$dir" = "." ]; then
  exec "${EDITOR:-hx}" "$(date -I).$base"
else
  exec "${EDITOR:-hx}" "$dir/$(date -I).$base"
fi
