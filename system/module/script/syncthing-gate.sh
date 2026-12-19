#!/bin/sh
# Event-driven reconciler: fills the nftables set `trusted-lan-ifaces` from the devices of active trusted
# NetworkManager connections, and starts/stops users' syncthing.service strictly on a trusted network.
# With --current-user, only (re)gates the calling user's Syncthing. Expects these variables ("" when unset):
#   TRUSTED_UUIDS_FILE    Trusted NetworkManager connection UUIDs, one per line
#   TRUSTED_SUBNETS_FILE  Trusted IPv4/IPv6 CIDR subnets, one per line
#   TRUSTED_INTERFACES    Space-separated trusted interface patterns (e.g. "wg0 tailscale*")

trusted_uuid_ifaces() {
  [ -n "$TRUSTED_UUIDS_FILE" ] || return 0
  (nmcli -t -f UUID,DEVICE con show --active 2>/dev/null || true) | while IFS=: read -r uuid dev; do
    if [ -n "$dev" ] && [ -n "$uuid" ] && grep -Fixq -e "$uuid" "$TRUSTED_UUIDS_FILE"; then
      printf '%s\n' "$dev"
    fi
  done
}

sync_nft_trusted_ifaces() {
  [ -n "$TRUSTED_UUIDS_FILE" ] || return 0
  if ! nft list set inet nixos-fw trusted-lan-ifaces >/dev/null 2>&1; then
    return 0
  fi
  if ! {
    printf 'flush set inet nixos-fw trusted-lan-ifaces\n'
    trusted_uuid_ifaces | sort -u | while IFS= read -r dev; do
      case "$dev" in
      "" | *[!a-zA-Z0-9._@-]*) continue ;;
      esac
      printf 'add element inet nixos-fw trusted-lan-ifaces { "%s" }\n' "$dev"
    done
  } | nft -f -; then
    printf 'syncthing-gate: failed to reconcile inet nixos-fw trusted-lan-ifaces\n' >&2
  fi
}

is_trusted_network() {
  if [ -n "$TRUSTED_UUIDS_FILE" ] && [ -n "$(trusted_uuid_ifaces)" ]; then
    return 0
  fi
  if [ -n "$TRUSTED_INTERFACES" ]; then
    # Require LOWER_UP carrier so administratively-up unplugged NICs never match
    active_devs=$(ip -o link show up 2>/dev/null | awk -F': ' '/LOWER_UP/ { print $2 }' | cut -d@ -f1 || true)
    set -f # Split the device & pattern lists without matching patterns against files
    for dev in $active_devs; do
      for pattern in $TRUSTED_INTERFACES; do
        # shellcheck disable=SC2254 # Glob pattern on purpose
        case "$dev" in
        $pattern)
          set +f
          return 0
          ;;
        esac
      done
    done
    set +f
  fi
  if [ -n "$TRUSTED_SUBNETS_FILE" ]; then
    # Use iproute2 kernel CIDR prefix matching (`root <cidr>`) so supernets like fd00::/8 match active /64 routes
    while IFS= read -r cidr; do
      [ -n "$cidr" ] || continue
      case "$cidr" in
      *:*)
        if [ -n "$(ip -6 -o route show root "$cidr" 2>/dev/null || true)" ]; then
          return 0
        fi
        ;;
      *)
        if [ -n "$(ip -4 -o route show root "$cidr" 2>/dev/null || true)" ]; then
          return 0
        fi
        ;;
      esac
    done <"$TRUSTED_SUBNETS_FILE"
  fi
  return 1
}

# Run systemctl against the user manager of user $2 (UID $1). Not `systemctl --machine=<user>@.host --user`: it
# refuses `cat` ("Cannot remotely cat units") and opens a PAM login session through systemd-run on every call
user_systemctl() {
  uid=$1
  user=$2
  shift 2
  runuser -u "$user" -- env XDG_RUNTIME_DIR="/run/user/$uid" systemctl --user "$@"
}

if [ "${1:-}" != "--current-user" ]; then
  sync_nft_trusted_ifaces
fi

action="stop"
if is_trusted_network; then
  action="start"
fi

if [ "${1:-}" = "--current-user" ]; then
  if [ "$(systemctl --user show --property=LoadState --value syncthing.service 2>/dev/null || true)" = loaded ]; then
    systemctl --user --no-block "$action" syncthing.service || true
  fi
  exit 0
fi

# Every user whose service manager runs (lingering or logged in) and defines syncthing.service
(loginctl list-users --no-legend 2>/dev/null || true) | awk '{ print $1, $2 }' | while read -r uid user; do
  case "$uid" in
  "" | *[!0-9]*) continue ;;
  esac
  [ -S "/run/user/$uid/systemd/private" ] || continue
  if [ "$(user_systemctl "$uid" "$user" show --property=LoadState --value syncthing.service 2>/dev/null || true)" = loaded ]; then
    user_systemctl "$uid" "$user" --no-block "$action" syncthing.service || true
  fi
done
