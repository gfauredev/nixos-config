#!/bin/sh
# Send the hostname over DHCP only on trusted Wi-Fi/Ethernet connections (UUIDs in TRUSTED_UUIDS_FILE), never elsewhere
nmcli -t -f UUID,TYPE connection show | while IFS=: read -r uuid type; do
  case "$type" in
  802-11-wireless | 802-3-ethernet) ;;
  *) continue ;;
  esac
  want=default
  if grep -Fixq -e "$uuid" "$TRUSTED_UUIDS_FILE"; then
    want=yes
  fi
  for prop in ipv4.dhcp-send-hostname ipv6.dhcp-send-hostname; do
    case "$(nmcli -g "$prop" connection show uuid "$uuid" 2>/dev/null || true)" in
    *default* | -1*) cur=default ;;
    *yes* | *true* | 1*) cur=yes ;;
    *) cur=no ;;
    esac
    if [ "$cur" != "$want" ]; then
      nmcli connection modify uuid "$uuid" "$prop" "$want" ||
        printf 'nm-trusted-hostname: failed to set %s=%s on %s\n' "$prop" "$want" "$uuid" >&2
    fi
  done
done
