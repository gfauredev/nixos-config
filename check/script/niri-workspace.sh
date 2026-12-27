#!/bin/sh
# Unit tests of the workspace keys on Niri (stubbed niri)
# Usage: niri-workspace.sh SCRIPT
set -eu
script="$1"
mkdir bin
cat >bin/niri <<'EOF'
#!/bin/sh
if [ "$2" = --json ]; then
  cat "$STATE"
else
  shift 2 # msg action
  echo "$*" >> "$LOG"
fi
EOF
chmod +x bin/niri
export PATH="$PWD/bin:$PATH" STATE="$PWD/state" LOG="$PWD/log" PINNED="int dpp" LAUNCHER="echo launcher"
cat >state <<'EOF'
[
  { "name": "int", "output": "eDP-1", "is_focused": true, "active_window_id": 1 },
  { "name": "web", "output": "DP-1", "is_focused": false, "active_window_id": 2 },
  { "name": "cli", "output": "DP-1", "is_focused": false, "active_window_id": null },
  { "name": "dpp", "output": "DP-1", "is_focused": false, "active_window_id": null }
]
EOF

expect() { # EXPECTED ARGS…: actions asked to Niri, separated by "; "
  want="$1"
  shift
  : >log
  sh "$script" "$@"
  got=$(paste -sd';' log | sed 's/;/; /g')
  [ "$got" = "$want" ] || {
    echo "FAIL $*: got '$got' want '$want'" >&2
    exit 1
  }
}
expect "focus-workspace web" focus web "true a" "true b"
expect "spawn -- true b" focus int "true a" "true b"
expect "move-workspace-to-monitor --reference cli eDP-1; focus-workspace cli; spawn -- true a" \
  focus cli "true a" "true b"
expect "focus-workspace dpp; spawn -- echo launcher" focus dpp "missing-command a" "true b"
expect "move-window-to-workspace web" move web
expect "move-workspace-to-monitor --reference cli eDP-1; move-window-to-workspace cli" move cli
expect "move-workspace-to-monitor-next" move int
