#!/bin/sh

set -eu
DURATION="${1:-30}"

case "$DURATION" in
"" | *[!0-9smhd.]* | .* | -*)
  printf 'Usage: usbunguard [duration] (e.g. 30, 60s, 2m)\n' >&2
  exit 2
  ;;
esac

case "$DURATION" in
*[smhd]) LABEL="$DURATION" ;;
*) LABEL="${DURATION}s" ;;
esac

# Run allow + sleep + restore inside a single sudo session so sudo credential
# expiry during a long sleep can never leave ImplicitPolicyTarget=allow.
sudo sh -eu -c '
  duration="$1"
  label="$2"
  restore() {
    usbguard set-parameter ImplicitPolicyTarget block
  }
  trap restore EXIT
  trap "exit 130" INT TERM HUP
  usbguard set-parameter ImplicitPolicyTarget allow
  printf "USBGuard ImplicitPolicyTarget=allow for %s (Ctrl-C to re-enable immediately)...\n" "$label"
  sleep "$duration"
' _ "$DURATION" "$LABEL"
