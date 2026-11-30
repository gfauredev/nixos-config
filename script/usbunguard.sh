#!/bin/sh

set -eu
DURATION="${1:-30}"

case "$DURATION" in
"" | *[!0-9smhd.]* | .* | -*)
  printf 'Usage: usbunguard [duration] (e.g. 30, 60s, 2m)\n' >&2
  exit 2
  ;;
esac

# Run allow + sleep + restore inside a single sudo session so sudo credential
# expiry during a long sleep can never leave ImplicitPolicyTarget=allow.
sudo sh -eu -c '
  duration="$1"
  restore() {
    usbguard set-parameter ImplicitPolicyTarget block
  }
  trap restore EXIT
  trap "exit 130" INT TERM HUP
  usbguard set-parameter ImplicitPolicyTarget allow
  printf "USBGuard ImplicitPolicyTarget=allow for %ss (Ctrl-C to re-enable immediately)...\n" "$duration"
  sleep "$duration"
' _ "$DURATION"
