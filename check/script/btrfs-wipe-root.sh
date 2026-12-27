#!/bin/sh
# Unit tests of the root impermanence initrd script, on plain directories (stubbed mount & btrfs)
# Usage: btrfs-wipe-root.sh SCRIPT
set -eu
top="$TMPDIR/top"
mkdir -p "$top/root/srv" "$top/old_roots/stale" "$top/old_roots/recent"
echo data >"$top/root/srv/file"
touch -d '45 days ago' "$top/root" # / unchanged for longer than the retention
touch -d '40 days ago' "$top/old_roots/stale"
touch -d '20 days ago' "$top/old_roots/recent"

mount() { :; }
umount() { :; }
btrfs() {
  case "$2" in
  create) mkdir "$3" ;;
  delete) rm -r "$4" ;;
  *) return 1 ;;
  esac
}
export CRYPTROOT_DEVICE=/dev/null OLD_ROOTS_DAYS=30
sed "s|/btrfs_tmp|$top|g" "$1" >wipe.sh
# shellcheck source=/dev/null
(. ./wipe.sh)

fail() {
  echo "FAIL $1" >&2
  exit 1
}
[ -z "$(ls -A "$top/root")" ] || fail "the new root is not empty"
[ "$(cat "$top"/old_roots/*/srv/file)" = data ] || fail "the root just archived was pruned"
[ -e "$top/old_roots/recent" ] || fail "a recent archive was pruned"
[ ! -e "$top/old_roots/stale" ] || fail "an old archive was kept"
