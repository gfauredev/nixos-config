#!/bin/sh
# Activate each Home Manager home pre-installed by the live ISO installer, rooted at "$PREFIX<user>"
# Give NetworkManager & Blocky a brief window on first boot so activation can pull config flakes when online
if command -v nm-online >/dev/null 2>&1; then
  nm-online -q -t 10 || true
fi
if [ "${WAIT_BLOCKY:-0}" = 1 ]; then
  i=0
  while [ "$i" -lt 5 ] && ! systemctl is-active --quiet blocky.service; do
    sleep 1
    i=$((i + 1))
  done
fi

failed=0
for root in "$PREFIX"*; do
  [ -e "$root/activate" ] || continue
  user=${root#"$PREFIX"}
  if ! id "$user" >/dev/null 2>&1; then
    echo "No user $user, skipping $root"
    continue
  fi
  echo "Activating the Home Manager home of $user ($(readlink "$root"))"
  # Login environment of the user, files in the way are kept with a suffix instead of failing
  if runuser -l "$user" -c "HOME_MANAGER_BACKUP_EXT=before-home-manager $root/activate"; then
    rm "$root" # Home Manager’s own profile now keeps it from garbage collection
  else
    echo "Activation of $user's home failed, retried at next boot, or run as $user: $(readlink "$root")/activate"
    failed=1
  fi
done
exit "$failed"
