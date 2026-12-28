#!/bin/sh
# Extract archives in the current directory: directly if they hold a single file or directory, else in a directory named
# after them. Trashes the ones extracted next to themselves
# Usage: ex ARCHIVE...
set -eu

if [ "$#" -eq 0 ]; then
  printf 'Usage: ex ARCHIVE...\n' >&2
  exit 2
fi

tmp=""
trap 'rm -rf "$tmp"' EXIT
trap 'exit 130' INT TERM HUP

extract() {
  tmp=$(mktemp -d ./.extract-XXXXXX) || return
  case "$1" in
  *.iso | *.rpm) bsdtar -xf "$1" -C "$tmp" || return ;; # 7-Zip loses the permissions of the former, half opens the latter
  *)
    # 7-Zip for what ouch lacks (RAR, DEB, EXE, passwords…), and 7z, of which it loses the permissions
    if [ "${1%.7z}" != "$1" ] || ! ouch decompress --quiet --yes --dir "$tmp" "$1" </dev/null >/dev/null 2>&1; then
      rm -rf "$tmp" && mkdir -m 700 "$tmp" && 7zz x -y -o"$tmp" "$1" || return
    fi
    ;;
  esac

  case "$(find "$tmp" -mindepth 1 -maxdepth 1 -printf . | wc -c)" in
  0)
    printf 'ex: %s is empty\n' "$1" >&2
    return 1
    ;;
  1) from=$(find "$tmp" -mindepth 1 -maxdepth 1) to=./$(basename "$from") ;;
  *) from=$tmp to=./$(basename "$1" | sed -E 's/(\.tar)?\.[^.]+$//') ;;
  esac
  if [ -e "$to" ] || [ -L "$to" ]; then
    printf 'ex: %s already exists\n' "$to" >&2
    return 1
  fi
  mv "$from" "$to" || return
  if [ "$(realpath "$(dirname "$1")")" = "$(pwd -P)" ]; then
    trash "$1"
  fi
}

failed=0
for archive in "$@"; do
  case "$archive" in /*) ;; *) archive=./$archive ;; esac # Never taken for an option
  if ! extract "$archive"; then
    printf 'ex: could not extract %s\n' "$archive" >&2
    failed=1
  fi
  rm -rf "$tmp"
done
exit "$failed"
