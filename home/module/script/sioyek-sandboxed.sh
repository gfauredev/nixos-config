#!/bin/sh
# Launch the NixPak sioyek sandbox exposing only the opened PDF, read-only, via SIOYEK_SANDBOX_SRC/DST
# (resolved by the NixPak launcher into a --ro-bind-try SRC DST). The sandbox otherwise sees none of the host files.
# Expects SIOYEK_PAK (the NixPak sioyek executable) in the environment.
set -eu

runtime_dir="${XDG_RUNTIME_DIR:-/run/user/$(id -u)}"
bound=false
for arg in "$@"; do
  shift
  if ! $bound && [ -f "$arg" ]; then
    src=$(realpath -e -- "$arg")
    case "$src" in
    # Shadowed inside the sandbox (its own /tmp tmpfs, its own document portal view): mount elsewhere
    /tmp/* | "$runtime_dir"/doc/*)
      dst="$runtime_dir/sioyek-open/$(printf '%s' "$src" | sha256sum | cut -c1-16)/$(basename -- "$src")"
      ;;
    *) dst="$src" ;;
    esac
    export SIOYEK_SANDBOX_SRC="$src" SIOYEK_SANDBOX_DST="$dst"
    bound=true
    arg="$dst"
  fi
  set -- "$@" "$arg"
done

cd / # Host cwd doesn't exist inside the sandbox
exec "$SIOYEK_PAK" "$@"
