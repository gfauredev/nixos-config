#!/bin/sh
# Wait for the session to be locked (screens covered by the lock screen, as told to logind by Niri), 4 s at most:
# logind suspends anyway after InhibitDelayMaxSec (5 s)
i=0
while [ "$i" -lt 40 ]; do
  if [ "$(loginctl show-session "${XDG_SESSION_ID:-auto}" --property=LockedHint --value)" = yes ]; then
    exit 0
  fi
  sleep 0.1
  i=$((i + 1))
done
printf 'wait-locked: session still not locked, suspending anyway\n' >&2
exit 1
