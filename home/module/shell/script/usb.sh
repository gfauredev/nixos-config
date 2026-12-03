#!/bin/sh

set -eu

if [ -n "${1:-}" ]; then
  devs="$*"
else
  lsblk --output TRAN,NAME,SIZE,MOUNTPOINTS || udisksctl status
  printf "Space-separated device(s) to (un)mount, without /dev/ : "
  read -r devs
fi
for dev in $devs; do
  case "$dev" in
  "" | *[!a-zA-Z0-9._-]* | .* | -*)
    printf 'Invalid device name: %s\n' "$dev" >&2
    continue
    ;;
  esac
  if findmnt "/dev/$dev" >/dev/null 2>&1; then # If the device is mounted, unmount
    mountpoint=$(findmnt -n -o TARGET "/dev/$dev")
    parent=$(lsblk -no PKNAME "/dev/$dev" 2>/dev/null | head -n1 || true)
    udisksctl unmount -b "/dev/$dev" || continue
    if printf '%s' "$mountpoint" | grep -q back; then
      smart_dev="${parent:-$dev}"
      printf '%s seems to be a backup device, SMART health test on /dev/%s\n' "$dev" "$smart_dev"
      sudo smartctl -x "/dev/$smart_dev" || true
    fi
    # Only power off the drive once no other partitions on the same disk remain mounted
    disk_dev="${parent:-$dev}"
    remaining=$(lsblk -nr -o MOUNTPOINTS "/dev/$disk_dev" 2>/dev/null | grep -v '^$' || true)
    if [ -z "$remaining" ]; then
      udisksctl power-off -b "/dev/$dev"
    fi
    if [ -h "$HOME/usb" ] && [ -z "$(ls -A "/run/media/$USER" 2>/dev/null)" ]; then
      rm "$HOME/usb" # Remove USB link only when no other USB drives remain
    fi
  else # Else mount it
    udisksctl mount -b "/dev/$dev" || continue
    if [ -e "/run/media/$USER" ] && ! [ -h "$HOME/usb" ]; then
      ln -s "/run/media/$USER" "$HOME/usb" # Create USB link if needed
    fi
  fi
done
