#!/bin/sh

set -eu

# Quickly compile Typst files (use -w/--watch to also launch typst watch --open)
watch=false
case "${1:-}" in
-w | --watch)
  watch=true
  shift
  ;;
-h | --help)
  printf 'Usage: %s [-w|--watch] [file.typ ...]\n' "$(basename "$0")"
  exit 0
  ;;
esac

if [ "$#" -eq 0 ]; then
  # By default: compile the most recently modified Typst file
  latest=$(find . -maxdepth 1 -name '*.typ' -printf '%T@ %p\n' | sort -rn | head -n1 | cut -d' ' -f2- || true)
  if [ -z "$latest" ]; then
    echo "typ: no .typ files found in current directory" >&2
    exit 1
  fi
  typst compile "$latest"
elif [ "$#" -eq 1 ]; then
  # One main file passed: edit it (with optional watch preview) and compile afterwards
  if [ "$watch" = true ]; then
    typst watch "$1" --open >/dev/null 2>&1 &
    pid_preview=$!
    trap 'kill "$pid_preview" 2>/dev/null || true' EXIT INT TERM HUP
    "${EDITOR:-hx}" "$1"
    kill "$pid_preview" 2>/dev/null || true
    trap - EXIT INT TERM HUP
  else
    "${EDITOR:-hx}" "$1"
  fi
  typst compile "$1" # Compile file for final use
else
  # Several Typst files passed: compile them all
  for f in "$@"; do
    typst compile "$f"
  done
fi
