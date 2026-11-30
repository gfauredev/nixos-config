#!/bin/sh

set -eu

if [ "$#" -ne 2 ]; then
  printf 'Usage: %s <source> <destination>\n' "$(basename "$0")" >&2
  exit 2
fi

CONFIG="${XDG_CONFIG_HOME:-$HOME/.config}"
EXCLUDE="$CONFIG/backup/exclude-common.glob"

case "$1$2" in
*proton* | *pdrive*)
  exec rclone sync "$1" "$2" \
    --exclude-from "$EXCLUDE" \
    --fast-list --update --track-renames --progress \
    --protondrive-replace-existing-draft
  ;;
*)
  exec rclone sync "$1" "$2" \
    --exclude-from "$EXCLUDE" \
    --fast-list --update --track-renames --progress
  ;;
esac
