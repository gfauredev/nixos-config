#!/bin/sh
# disko hook, once $device is formatted with the throwaway key $LUKS_INIT_KEY: replace it by a TPM2 slot if has_tpm2
# (defined by the caller) succeeds, else warn that the disk has a dummy passphrase
# shellcheck disable=SC2154 # device is set by disko
if [ -s "$LUKS_INIT_KEY" ]; then
  if has_tpm2; then
    systemd-cryptenroll \
      --unlock-key-file="$LUKS_INIT_KEY" \
      --tpm2-device=auto \
      --tpm2-pcrs="" \
      --tpm2-with-pin=no \
      --wipe-slot=password \
      "$device"
  else
    printf 'WARNING: no TPM2 device found; %s formatted with dummy passphrase "password" — change it after boot!\n' "$device" >&2
  fi
  rm -f "$LUKS_INIT_KEY"
fi
