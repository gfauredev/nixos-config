#!/bin/sh
# Run PROGRAM [ARGS…] inside a pasta user+netns, host loopback unmapped, LAN/link-local/ULA egress blocked by the
# nftables rules in $NFT_RULES (see wrapIsolatedNet in ../sandbox.nix, which sets DASH ID NFT NFT_RULES PASTA UNSHARE)
set -eu

# pasta maps the caller to uid 0 (with full caps) in its userns: after loading nft rules,
# map back to the real uid/gid so the app never runs as namespace root (Chromium/Electron refuse it)
outer_uid=$("$ID" -u)
outer_gid=$("$ID" -g)
# shellcheck disable=SC2016
exec "$PASTA" \
  --quiet \
  --config-net \
  --map-host-loopback none \
  --map-guest-addr none \
  --dns-forward 169.254.1.1 \
  -t none \
  -u none \
  -T none \
  -U none -- \
  "$DASH" -eu -c '
    "$1" -f "$2"
    unshare="$3"
    uid="$4"
    gid="$5"
    shift 5
    exec "$unshare" --user --map-user="$uid" --map-group="$gid" -- "$@"
  ' _ "$NFT" "$NFT_RULES" "$UNSHARE" "$outer_uid" "$outer_gid" "$@"
