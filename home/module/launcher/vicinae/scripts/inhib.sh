#!/bin/sh
# @vicinae.schemaVersion 1
# @vicinae.title inhib
# @vicinae.mode fullOutput
# @vicinae.exec ["/bin/sh"]
# @vicinae.argument1 { "type": "text", "placeholder": "30m (optional)", "optional": true }

DEFAULT_DURATION="30m"
KILLED_ANY=0

# Kill any existing inhib.sh sleep inhibitors (leave backup/cfg inhibitors alone)
PIDS="$(pgrep -f "systemd-inhibit.*--who=inhib.sh" 2>/dev/null)"
if [ -n "$PIDS" ]; then
  # shellcheck disable=SC2086
  kill $PIDS 2>/dev/null
  KILLED_ANY=1
  notify-send -u low "Inhibition cancelled" "Terminated active sleep inhibitor(s)"
fi

# - If an argument: inhibit for the provided duration
# - If no argument and no prior inhibitor: inhibit for 30 minutes
# - If no argument and prior inhibitors (killed): stop inhibition
DURATION="${1:-}"
if [ -z "$DURATION" ]; then
  if [ "$KILLED_ANY" -eq 1 ]; then
    exit 0
  fi
  DURATION="$DEFAULT_DURATION"
fi

PARSED_DURATION=$(printf '%s' "$DURATION" | sed -E 's/([0-9]+)d/\1 days /g; s/([0-9]+)h/\1 hours /g; s/([0-9]+)m/\1 minutes /g; s/([0-9]+)s/\1 seconds /g')
UNTIL=$(date -d "now + $PARSED_DURATION" "+%H:%M:%S" 2>/dev/null || printf 'unknown')

# Spawn inhibitor in background (close stdio so Vicinae fullOutput returns immediately)
(
  notify-send "Inhibiting Sleep & Idle" "Will be disabled for $DURATION"

  if ! systemd-inhibit \
    --what="sleep:idle:handle-lid-switch" \
    --who="inhib.sh" \
    --why="Inhibit sleep for $DURATION (until $UNTIL)" \
    --mode="block" \
    sleep "$DURATION"; then
    notify-send -u critical "Failed to inhibit" "Check system permissions"
  fi
) >/dev/null 2>&1 </dev/null &
