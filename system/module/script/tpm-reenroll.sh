#!/bin/sh
# (Re-)enroll the TPM2 unlock of the root LUKS2 volume, replacing any previous TPM2 enrollment.
# Run after enforcing Secure Boot, after a firmware/dbx update changed PCR 7, or to switch PIN on/off.
# On a freshly installed host (TPM2-only without PCRs, or dummy "password"), enrolls a recovery key first,
# unlocks automatically, hardens the TPM2 slot with PCR 7+15 (+ optional PIN), and removes the dummy password.
# Defaults (LUKS_DEVICE, TPM2_PCRS, TPM2_PIN) come from the NixOS filesystem.tpm2 options.
set -eu

usage() {
  printf 'Usage: tpm-reenroll [--pin|--no-pin]\n'
  printf '  Device: %s\n  PCRs:   %s\n  PIN:    %s (default)\n' "$LUKS_DEVICE" "$TPM2_PCRS" "$TPM2_PIN"
  printf 'Enrolls a recovery key first if none exists, then binds TPM2 (with or without PIN).\n'
  printf 'When re-enrolling after a PCR change, unlocking asks for the recovery key or passphrase.\n'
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

has_dummy_password() {
  printf '%s' password | cryptsetup open --test-passphrase "$LUKS_DEVICE" 2>/dev/null
}

if ! systemd-cryptenroll --tpm2-device=list 2>/dev/null | grep -q '^/'; then
  printf 'tpm-reenroll: no TPM2 device found\n' >&2
  if has_dummy_password; then
    printf 'To replace the dummy "password" passphrase without TPM2, run:\n' >&2
    printf '  sudo cryptsetup luksChangeKey %s\n' "$LUKS_DEVICE" >&2
    printf 'or enroll a random recovery key and wipe the dummy password:\n' >&2
    printf '  sudo systemd-cryptenroll %s --recovery-key --wipe-slot=password\n' "$LUKS_DEVICE" >&2
  fi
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

slots=$(systemd-cryptenroll "$LUKS_DEVICE")
has_recovery=false
has_tpm2=false
has_password=false
printf '%s\n' "$slots" | awk '$2 == "recovery" { f = 1 } END { exit !f }' && has_recovery=true
printf '%s\n' "$slots" | awk '$2 == "tpm2" { f = 1 } END { exit !f }' && has_tpm2=true
printf '%s\n' "$slots" | awk '$2 == "password" { f = 1 } END { exit !f }' && has_password=true

tmp=""
cleanup() { [ -z "$tmp" ] || rm -rf "$tmp"; }
trap cleanup EXIT INT TERM

# Determine if the volume can be unlocked non-interactively (dummy "password" or initial PCR-less/PIN-less TPM2)
unlock_mode=prompt
wipe_slots=tpm2
if $has_password && has_dummy_password; then
  tmp=$(umask 077 && mktemp -d -p "${XDG_RUNTIME_DIR:-/tmp}" tpm-reenroll.XXXXXX)
  (umask 077 && printf '%s' password >"$tmp/pw")
  unlock_mode=keyfile
  wipe_slots=tpm2,password
elif $has_tpm2 && cryptsetup luksDump "$LUKS_DEVICE" | awk '
  /systemd-tpm2/ { in_tok = 1; nopcr = 0; nopin = 0; next }
  in_tok && /^[[:space:]]*[0-9]+:/ { in_tok = 0 }
  in_tok && /tpm2-hash-pcrs:[[:space:]]*$/ { nopcr = 1 }
  in_tok && /tpm2-pin:[[:space:]]*false[[:space:]]*$/ { nopin = 1 }
  in_tok && nopcr && nopin { ok = 1 }
  END { exit !ok }
'; then
  unlock_mode=tpm2
fi

run_enroll() {
  case "$unlock_mode" in
  keyfile) systemd-cryptenroll "$LUKS_DEVICE" --unlock-key-file="$tmp/pw" "$@" ;;
  tpm2) systemd-cryptenroll "$LUKS_DEVICE" --unlock-tpm2-device=auto "$@" ;;
  prompt) systemd-cryptenroll "$LUKS_DEVICE" "$@" ;;
  esac
}

if ! $has_recovery; then
  printf 'No recovery key enrolled yet: enrolling one first (store it safely in your password manager!)\n'
  run_enroll --recovery-key
fi

printf 'Enrolling TPM2 (PIN: %s, PCRs: %s) on %s\n' "$pin" "$TPM2_PCRS" "$LUKS_DEVICE"
# Enrolls first, then wipes the previous TPM2 slot (and dummy "password" slot if present)
run_enroll \
  --wipe-slot="$wipe_slots" \
  --tpm2-device=auto \
  --tpm2-with-pin="$pin" \
  --tpm2-pcrs="$TPM2_PCRS"

systemd-cryptenroll "$LUKS_DEVICE" # List remaining key slots
