#!/bin/sh
# Move autobrr state from its legacy DynamicUser location to the static AUTOBRR_USER's /var/lib/autobrr
# Seamlessly migrate legacy DynamicUser state symlink to static autobrr user
if [ -L /var/lib/autobrr ] && [ -d /var/lib/private/autobrr ]; then
  rm -f /var/lib/autobrr
  mv /var/lib/private/autobrr /var/lib/autobrr
  chown -R "$AUTOBRR_USER:$AUTOBRR_USER" /var/lib/autobrr
fi
# Upstream autobrr module writes config.toml under /var/lib/private/autobrr/config.toml via tmpfiles
if [ -e /var/lib/private/autobrr/config.toml ]; then
  install -d -m 0700 -o "$AUTOBRR_USER" -g "$AUTOBRR_USER" /var/lib/autobrr
  target=$(readlink -f /var/lib/private/autobrr/config.toml)
  case "$target" in
  /nix/store/*)
    ln -sfn "$target" /var/lib/autobrr/config.toml
    ;;
  *)
    # /var/lib/private is 0700 root:root; copy regular files so user autobrr can read them
    install -m 0600 -o "$AUTOBRR_USER" -g "$AUTOBRR_USER" "$target" /var/lib/autobrr/config.toml
    ;;
  esac
fi
