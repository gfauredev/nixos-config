#!/bin/sh
# Notify when the last complete backup is BACKUP_MAX_DAYS old or more, or when there is none
# Its date (seconds since the epoch) is written by ../shell/script/backup.sh
last=$(cat "${XDG_STATE_HOME:-$HOME/.local/state}/backup/last" 2>/dev/null || true)
case "$last" in
"" | *[!0-9]*) message="No complete backup made from this computer yet" ;;
*)
  days=$((($(date +%s) - last) / 86400))
  if [ "$days" -lt "$BACKUP_MAX_DAYS" ]; then
    exit 0
  fi
  message="Last complete backup $days days ago"
  ;;
esac
# Stays until dismissed, the next one replaces it
exec notify-send --app-name=back --expire-time=0 --hint=string:x-dunst-stack-tag:backup "Time to back up" "$message"
