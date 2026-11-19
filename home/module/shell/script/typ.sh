#!/bin/sh

# Quickly compile Typst files
if [ "$#" -eq 0 ]; then
  # By default: compiles the most recently modified Typst file
  latest=$(find . -maxdepth 1 -name '*.typ' -printf '%T@ %p\n' | sort -rn | head -n1 | cut -d' ' -f2-)
  if [ -z "$latest" ]; then
    echo "typ: no .typ files found in current directory" >&2
    exit 1
  fi
  typst compile "$latest"
elif [ "$#" -eq 1 ]; then
  # One main file passed: open preview on it, edit it, compiles it afterwards
  typst watch "$1" --open >/dev/null 2>&1 &
  pid_preview=$!
  trap 'kill "$pid_preview" 2>/dev/null' EXIT INT TERM HUP
  $EDITOR "$1"
  kill "$pid_preview" 2>/dev/null
  trap - EXIT INT TERM HUP
  typst compile "$1" # Compile file for final use
else
  # Several Typst files passed: compile them all
  for f in "$@"; do
    typst compile "$f"
  done
fi
