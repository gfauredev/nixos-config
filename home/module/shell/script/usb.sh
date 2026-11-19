#!/bin/sh

if [ "${1:-}" ]; then
  devs="$*"
else
  lsblk --output TRAN,NAME,SIZE,MOUNTPOINTS || udisksctl status
  printf "Space-separated device(s) to (un)mount, without /dev/ : "
  read -r devs
fi
for dev in $devs; do
  if findmnt "/dev/$dev"; then # If the device is mounted, unmount
    mountpoint=$(findmnt -n -o TARGET "/dev/$dev")
    udisksctl unmount -b "/dev/$dev" || continue
    if printf '%s' "$mountpoint" | grep -q back; then
      printf '%s seems to be a backup device, SMART health test\n' "$dev"
      sudo smartctl -x "/dev/$dev"
    fi
    udisksctl power-off -b "/dev/$dev"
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
