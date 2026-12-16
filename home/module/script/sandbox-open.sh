#!/bin/sh
# Launch a NixPak sandbox exposing only the opened file (first existing file argument, path or file:// URI) via
# SANDBOX_OPEN_SRC/DST, resolved by the NixPak launcher into a bind before bwrap starts: the sandbox sees no other
# host file. Expects SANDBOX_PAK (the NixPak executable) and SANDBOX_APP (a name for shadowed paths, see below)
set -eu

runtime_dir="${XDG_RUNTIME_DIR:-/run/user/$(id -u)}"
bound=false
for arg in "$@"; do
  shift
  path="$arg"
  case "$path" in
  file://*) # Desktop entries' %U: local file URI, percent-encoded
    path="${path#file://}"
    path="${path#localhost}"
    path=$(printf '%b' "$(printf '%s' "$path" | sed 's/\\/\\\\/g; s/%\([0-9A-Fa-f][0-9A-Fa-f]\)/\\x\1/g')")
    ;;
  esac
  if ! $bound && [ -f "$path" ]; then
    src=$(realpath -e -- "$path")
    case "$src" in
    # Shadowed inside the sandbox (its own /tmp tmpfs, its own document portal view): mount elsewhere
    /tmp/* | "$runtime_dir"/doc/*)
      dst="$runtime_dir/$SANDBOX_APP-open/$(printf '%s' "$src" | sha256sum | cut -c1-16)/$(basename -- "$src")"
      ;;
    *) dst="$src" ;;
    esac
    export SANDBOX_OPEN_SRC="$src" SANDBOX_OPEN_DST="$dst"
    bound=true
    arg="$dst"
  fi
  set -- "$@" "$arg"
done

cd / # Host cwd doesn't exist inside the sandbox
exec "$SANDBOX_PAK" "$@"
