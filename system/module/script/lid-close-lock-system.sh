#!/bin/sh
# Lock every session on lid close unless an external monitor is connected (docked)
drm_dir="${DRM_CLASS_DIR:-/sys/class/drm}"
for status_file in "$drm_dir"/card*-*/status; do
  [ -r "$status_file" ] || continue
  conn=$(basename "$(dirname "$status_file")")
  conn="${conn#card*-}"
  case "$conn" in
  eDP-* | LVDS-* | DSI-* | Writeback-* | Virtual-*) continue ;;
  esac
  if [ "$(cat "$status_file" 2>/dev/null || true)" = "connected" ]; then
    exit 0
  fi
done
exec loginctl lock-sessions
