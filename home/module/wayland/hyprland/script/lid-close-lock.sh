#!/bin/sh
# Lock the session on lid close unless an external monitor is connected (docked)
# LOCK_CMD, LOCK_SESSION_CMD & PAUSE_MEDIA_CMD are simple commands, word-split on purpose (SC2086)
drm_dir="${DRM_CLASS_DIR:-/sys/class/drm}"
saw_drm=0
for status_file in "$drm_dir"/card*-*/status; do
  [ -r "$status_file" ] || continue
  saw_drm=1
  conn=$(basename "$(dirname "$status_file")")
  conn="${conn#card*-}"
  case "$conn" in
  eDP-* | LVDS-* | DSI-* | Writeback-* | Virtual-*) continue ;;
  esac
  if [ "$(cat "$status_file" 2>/dev/null || true)" = "connected" ]; then
    exit 0
  fi
done
if [ "$saw_drm" -eq 0 ] && command -v hyprctl >/dev/null 2>&1; then
  ext_count=$(hyprctl monitors -j 2>/dev/null | jq '[.[] | select((.disabled // false | not) and (.name | test("^(eDP|LVDS|DSI|FALLBACK|HEADLESS|NOOP)") | not))] | length' 2>/dev/null || printf '0')
  if [ "${ext_count:-0}" -gt 0 ]; then
    exit 0
  fi
fi
# Lock immediately (bypasses idle/sleep/lid inhibitors); fall back to direct hyprlock if hypridle is inactive
# shellcheck disable=SC2086
$LOCK_SESSION_CMD || true
# shellcheck disable=SC2086
(timeout 2 $PAUSE_MEDIA_CMD >/dev/null 2>&1 &)
# shellcheck disable=SC2086
if ! pidof hyprlock >/dev/null 2>&1; then
  (
    sleep 0.25
    if ! pidof hyprlock >/dev/null 2>&1; then
      exec $LOCK_CMD
    fi
  ) >/dev/null 2>&1 </dev/null &
fi
