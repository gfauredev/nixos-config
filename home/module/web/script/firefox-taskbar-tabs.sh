#!/bin/sh
# Home Manager activation: merge our web apps (JSON file TASKBAR_WEBAPPS) into Firefox's Taskbar Tabs registry
# (TASKBAR_REGISTRY), replacing any entry with the same ID or start URL & container
# Expects TASKBAR_JQ & TASKBAR_INSTALL (jq & install executables), and Home Manager's run & warnEcho
current='{"version":1,"taskbarTabs":[]}'
if [ -s "$TASKBAR_REGISTRY" ]; then current=$(cat "$TASKBAR_REGISTRY"); fi
# shellcheck disable=SC2016 # jq program, not shell
if updated=$(printf '%s' "$current" | "$TASKBAR_JQ" -c --slurpfile ours "$TASKBAR_WEBAPPS" '
  $ours[0] as $o
  | .taskbarTabs = [
      (.taskbarTabs // [])[]
      | select(. as $t | $o | all(.id != $t.id and (.startUrl != $t.startUrl or .userContextId != $t.userContextId)))
    ] + $o
'); then
  if [ "$updated" != "$(printf '%s' "$current" | "$TASKBAR_JQ" -c .)" ]; then
    run mkdir -p "$(dirname "$TASKBAR_REGISTRY")"
    printf '%s\n' "$updated" | run --quiet "$TASKBAR_INSTALL" -m 600 /dev/stdin "$TASKBAR_REGISTRY"
  fi
else
  warnEcho "Unreadable $TASKBAR_REGISTRY: web app windows keep Firefox's random IDs"
fi
