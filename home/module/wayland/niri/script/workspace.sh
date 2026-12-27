#!/bin/sh
# Workspace keys behaving like the Hyprland ones (../../hyprland/lib.nix genBinds): Niri's named workspaces always
# exist, so an empty one stands for Hyprland's missing one and first comes to the focused monitor, unless tied to one
# Usage: niri-workspace focus NAME EMPTY_CMD ALREADY_CMD | niri-workspace move NAME
# PINNED: space separated names of the workspaces tied to a monitor. LAUNCHER: command replacing missing ones
# Commands are simple commands, word-split on purpose (SC2086)
set -eu
action="$1"
name="$2"

launch() {
  # shellcheck disable=SC2086
  set -- $1
  if ! command -v "$1" >/dev/null 2>&1; then
    # shellcheck disable=SC2086
    set -- $LAUNCHER
  fi
  exec niri msg action spawn -- "$@" # By Niri rather than from here: gets its own systemd scope
}

# One line: is NAME focused, is it empty, its monitor, the focused monitor
state=$(niri msg --json workspaces | jq -r --arg name "$name" '
  (map(select(.name == $name))[0]) as $target | (map(select(.is_focused))[0]) as $focused
  | [$target.is_focused, ($target.active_window_id == null), $target.output, $focused.output] | @tsv')
IFS=$(printf '\t') read -r focused empty output focused_output <<EOF
$state
EOF

if [ "$focused" = true ]; then
  case "$action" in
  focus) launch "$4" ;;
  move) exec niri msg action move-workspace-to-monitor-next ;;
  esac
fi

case " $PINNED " in
*" $name "*) ;;
*)
  if [ "$empty" = true ] && [ "$output" != "$focused_output" ]; then
    niri msg action move-workspace-to-monitor --reference "$name" "$focused_output"
  fi
  ;;
esac

case "$action" in
focus)
  niri msg action focus-workspace "$name"
  if [ "$empty" = true ]; then
    launch "$3"
  fi
  ;;
move) niri msg action move-window-to-workspace "$name" ;;
esac
