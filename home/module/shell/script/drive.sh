#!/bin/sh

set -eu

if [ "$#" -ne 2 ]; then
  printf 'Usage: %s <source> <destination>\n' "$(basename "$0")" >&2
  exit 2
fi

CONFIG="${XDG_CONFIG_HOME:-$HOME/.config}"
EXCLUDE="$CONFIG/backup/exclude-common.glob"
# Move files that sync would delete or overwrite in <destination> to a dated trash
# instead of destroying them (recovers from swapped arguments or an empty/unmounted source)
STAMP=$(date +%Y-%m-%d_%H%M%S)
DEST="${2%/}"
TRASH_EXCLUDE=""
case "$DEST" in
*:) # Remote root has no sibling: keep the trash inside it, excluded from the sync
  TRASH="$DEST.rclone-trash/$STAMP"
  TRASH_EXCLUDE="/.rclone-trash/**"
  ;;
*) TRASH="$DEST-trash/$STAMP" ;;
esac

case "$1$2" in
*proton* | *pdrive*)
  exec rclone sync "$1" "$2" \
    --backup-dir "$TRASH" ${TRASH_EXCLUDE:+--exclude "$TRASH_EXCLUDE"} \
    --exclude-from "$EXCLUDE" \
    --fast-list --update --track-renames --progress \
    --protondrive-replace-existing-draft
  ;;
*)
  exec rclone sync "$1" "$2" \
    --backup-dir "$TRASH" ${TRASH_EXCLUDE:+--exclude "$TRASH_EXCLUDE"} \
    --exclude-from "$EXCLUDE" \
    --fast-list --update --track-renames --progress
  ;;
esac
