#!/bin/sh

set -eu
DURATION="${1:-30}"

restore() {
  sudo usbguard set-parameter ImplicitPolicyTarget block
}

trap restore EXIT INT TERM HUP
sudo usbguard set-parameter ImplicitPolicyTarget allow
printf 'USBGuard ImplicitPolicyTarget=allow for %ss (Ctrl-C to re-enable immediately)...\n' "$DURATION"
sleep "$DURATION"
