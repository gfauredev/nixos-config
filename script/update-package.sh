#!/bin/sh
# Update what this repository pins by hand, as no flake input can follow it: NymVPN & Nym wallet (release files, whose
# names hold their version) and Chromium extensions. Run by update-lock.sh, needs curl, git, jq, nix, openssl & unzip
# Prints a "NAME OLD → NEW" line per update. When one fails, warns and leaves its files as they were
set -eu
cd "$(dirname "$0")/.."

warn() {
  echo "::warning::$*" >&2 # Shown by GitHub Actions
}

pinned_version() {
  sed -n 's/^ *version = "\(.*\)";$/\1/p' "$1"
}

# Update packages released together to the newest version having all their files: some releases have none for Linux
# Usage: update_release NAME REPOSITORY_URL TAG_PREFIX NIX_FILE...
update_release() {
  name=$1 url=$2 prefix=$3
  shift 3
  old=$(pinned_version "$1")
  # Without pre-releases (-beta.1…), newest first
  versions=$(git ls-remote --tags --refs "$url" "$prefix*" | sed "s|.*refs/tags/$prefix||" |
    grep -E '^[0-9]+(\.[0-9]+)+$' | sort -Vr)
  if ! printf '%s\n' "$versions" | grep -Fxq -e "$old"; then
    warn "$name: no release $old in $url, not updated"
    return
  fi
  for new in $versions; do
    [ "$new" != "$old" ] || return 0
    hashes=""
    for file in "$@"; do
      src=$(sed -n 's/^ *url = "\(.*\)";$/\1/p' "$file" | sed -E "s/\\$\{(finalAttrs\.)?version\}/$new/g")
      hash=$(nix store prefetch-file --json "$src" 2>/dev/null | jq -r .hash) || hash=""
      [ -n "$hash" ] || continue 2
      hashes="$hashes $hash"
    done
    for file in "$@"; do
      hashes=${hashes# }
      sed -i -e "s|^\( *version = \)\"$old\";|\1\"$new\";|" -e "s|^\( *hash = \)\".*\";|\1\"${hashes%% *}\";|" "$file"
      hashes=${hashes#* }
    done
    echo "$name $old → $new"
    return
  done
}

update_release NymVPN https://github.com/nymtech/nym-vpn-client nym-vpn-v package/nym-vpn-core.nix package/nym-vpn-app.nix
update_release 'Nym wallet' https://github.com/nymtech/nym nym-wallet-v package/nym-wallet.nix

lock=home/module/web/chromium-extension.json
old=$(cat "$lock")
if home/module/web/script/chromium-extensions-update.sh "$lock" >&2; then
  printf '%s' "$old" | jq -r --slurpfile new "$lock" 'to_entries[] | $new[0][.key] as $n
    | select(.value.version != $n.version) | "\($n.name) (Chromium) \(.value.version) → \($n.version)"'
else
  printf '%s\n' "$old" >"$lock"
  warn "Chromium extensions not updated"
fi
