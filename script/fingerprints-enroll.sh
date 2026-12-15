#!/bin/sh
# Clear existing/orphaned prints (including match-on-chip sensor flash, which otherwise causes
# "Enroll result: enroll-duplicate" after a reinstall) and enroll fingerprints for the current user.
set -eu

usage() {
  printf 'Usage: fingerprints-enroll [--clear-only | --no-clear] [--force-clear]\n'
  printf '  --clear-only   Wipe enrolled prints and sensor flash storage without enrolling\n'
  printf '  --no-clear     Skip clearing existing prints before enrolling\n'
  printf '  --force-clear  Clear sensor flash even if other users have prints in /var/lib/fprint\n'
}

clear=true
clear_only=false
force_clear=false
while [ $# -gt 0 ]; do
  case "$1" in
  --clear-only)
    clear_only=true
    clear=true
    shift
    ;;
  --no-clear)
    clear=false
    shift
    ;;
  --force-clear)
    force_clear=true
    shift
    ;;
  -h | --help)
    usage
    exit 0
    ;;
  *)
    usage >&2
    exit 2
    ;;
  esac
done

target_user="${SUDO_USER:-$USER}"

if $clear; then
  # First let fprintd delete any prints it tracks for this user
  sudo fprintd-delete "$target_user" 2>/dev/null || true

  # Match-on-chip sensors (e.g. Framework Goodix) keep templates in on-chip flash across OS reinstalls;
  # wiping on-chip storage clears all users on that sensor, so only do it when safe or forced.
  other_users=""
  if [ -d /var/lib/fprint ]; then
    other_users=$(sudo find /var/lib/fprint -mindepth 1 -maxdepth 1 ! -name "$target_user" -print 2>/dev/null || true)
  fi
  if [ -z "$other_users" ] || $force_clear; then
    printf 'Clearing fingerprint sensor hardware storage...\n'
    sudo systemctl stop fprintd.service 2>/dev/null || true
    python_bin=$(command -v python3)
    env_bin=$(command -v env)
    sudo "$env_bin" "GI_TYPELIB_PATH=${GI_TYPELIB_PATH:-}" "$python_bin" -c '
import gi
gi.require_version("FPrint", "2.0")
from gi.repository import FPrint

ctx = FPrint.Context()
devices = ctx.get_devices()
if not devices:
    print("No fingerprint devices found.")
for dev in devices:
    if dev.has_feature(FPrint.DeviceFeature.STORAGE_CLEAR):
        dev.open_sync()
        try:
            dev.clear_storage_sync()
            print(f"Cleared on-chip storage of {dev.get_name()} ({dev.get_driver()})")
        finally:
            dev.close_sync()
    else:
        print(f"{dev.get_name()} ({dev.get_driver()}) has no on-chip storage to clear.")
'
    if $force_clear; then
      sudo find /var/lib/fprint -mindepth 1 -maxdepth 1 -exec rm -rf -- {} + 2>/dev/null || true
    else
      sudo rm -rf "/var/lib/fprint/$target_user"
    fi
  else
    printf 'Other users have prints in /var/lib/fprint; skipping sensor flash wipe (pass --force-clear to wipe all).\n' >&2
  fi
fi

if $clear_only; then
  exit 0
fi

for finger in left-middle-finger left-index-finger right-thumb right-index-finger right-middle-finger; do
  printf 'PREPARE %s, ENROLL IS COMING …\n' "$finger"
  sleep 3
  sudo fprintd-enroll -f "$finger" "$target_user"
done

fprintd-list "$target_user"
