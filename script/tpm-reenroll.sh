#!/bin/sh
# (Re-)enroll the TPM2 unlock of the root LUKS2 volume, replacing any previous TPM2 enrollment.
# Run after enforcing Secure Boot, after a firmware/dbx update changed PCR 7, or to switch PIN on/off.
# Defaults (LUKS_DEVICE, TPM2_PCRS, TPM2_PIN) come from the NixOS filesystem.tpm2 options.
set -eu

usage() {
  printf 'Usage: tpm-reenroll [--pin|--no-pin]\n'
  printf '  Device: %s\n  PCRs:   %s\n  PIN:    %s (default)\n' "$LUKS_DEVICE" "$TPM2_PCRS" "$TPM2_PIN"
  printf 'Unlocking asks for the passphrase or recovery key: the TPM may no longer match the PCRs.\n'
}

pin="$TPM2_PIN"
case "${1:-}" in
"") ;;
--pin) pin=yes ;;
--no-pin) pin=no ;;
-h | --help)
  usage
  exit 0
  ;;
*)
  usage >&2
  exit 2
  ;;
esac

if [ "$(id -u)" -ne 0 ]; then
  exec sudo "$0" "$@"
fi

if [ -z "$(systemd-cryptenroll --tpm2-device=list 2>/dev/null | tail -n +2)" ]; then
  printf 'tpm-reenroll: no TPM2 device found\n' >&2
  exit 1
fi

# PCR 7 measures the Secure Boot state and keys: enrolling before keys are enforced breaks unlock right after
if ! bootctl status 2>/dev/null | grep -q 'Secure Boot: enabled'; then
  printf 'tpm-reenroll: Secure Boot is not enforced, PCR 7 will change once it is (re-run this afterwards).\n' >&2
  printf 'Continue anyway? [y/N] '
  read -r answer
  case "$answer" in
  [yY]*) ;;
  *) exit 1 ;;
  esac
fi

printf 'Enrolling TPM2 (PIN: %s, PCRs: %s) on %s\n' "$pin" "$TPM2_PCRS" "$LUKS_DEVICE"
# Enrolls first, then wipes the previous TPM2 slots (never the new one, nor passphrase/recovery slots)
systemd-cryptenroll "$LUKS_DEVICE" \
  --wipe-slot=tpm2 \
  --tpm2-device=auto \
  --tpm2-with-pin="$pin" \
  --tpm2-pcrs="$TPM2_PCRS"

systemd-cryptenroll "$LUKS_DEVICE" # List remaining key slots
