#!/bin/sh
# Export every NixOS system (except live), its disko script, every Home Manager home and the flake sources with all
# their inputs into a signed, zstd-compressed binary cache directory (e.g. on a USB disk), for fully offline installs.
# Incremental: store paths already in the cache are skipped, so re-running after updates only adds the new ones.
set -eu

usage() {
  printf 'Usage: nix-cache-export --key FILE|- [--prune] DIR [FLAKE]\n'
  printf '  --key FILE  Nix secret signing key (from nix key generate-secret), - reads it from stdin\n'
  printf '              e.g. pass show nix/offline-cache | nix-cache-export --key - /run/media/USER/DISK/nix-cache\n'
  printf '  --prune     Delete cached paths no longer needed by the current systems, homes & flake inputs\n'
  printf '  FLAKE       Flake to export (default: .), its nixosConfigurations & homeConfigurations\n'
  printf 'Writes DIR/systems (NAME TOPLEVEL DISKO DEVICE PERSIST AGEKEY, - when none), DIR/homes (NAME ACTIVATION)\n'
  printf '& DIR/flake (source path), read by the live ISO guided installer (cfg) and the README offline steps.\n'
}

key=""
prune=false
while [ $# -gt 0 ]; do
  case "$1" in
  --key)
    [ $# -ge 2 ] || {
      usage >&2
      exit 2
    }
    key="$2"
    shift 2
    ;;
  --prune)
    prune=true
    shift
    ;;
  -h | --help)
    usage
    exit 0
    ;;
  -*)
    usage >&2
    exit 2
    ;;
  *) break ;;
  esac
done
[ $# -ge 1 ] && [ $# -le 2 ] && [ -n "$key" ] || {
  usage >&2
  exit 2
}
dest=$(realpath -m "$1")
flake="${2:-.}"

tmp=$(umask 077 && mktemp -d -p "${XDG_RUNTIME_DIR:-/tmp}" nix-cache-export.XXXXXX)
trap 'rm -rf "$tmp"' EXIT INT TERM
if [ "$key" = - ]; then
  (umask 077 && cat >"$tmp/key") # Private tmpfs file, deleted on exit
  key="$tmp/key"
fi
[ -r "$key" ] || {
  printf 'nix-cache-export: cannot read secret key %s\n' "$key" >&2
  exit 1
}
key=$(realpath "$key")
mkdir -p "$dest"
store="file://$dest?compression=zstd&parallel-compression=true&secret-key=$key"

printf '==> Evaluating systems & homes of %s\n' "$flake"
nix eval --json "$flake#nixosConfigurations" --apply '
  cs: let p = d: { out = d.outPath; drv = d.drvPath; }; in builtins.mapAttrs (_: c: let f = c.config.filesystem; in {
    toplevel = p c.config.system.build.toplevel;
    disko = if f.disko.enable && c.config.system.build ? diskoScript then p c.config.system.build.diskoScript else null;
    device = c.config.disko.devices.disk.main.device or null;
    persist = if f.impermanence.enable then f.impermanence.persistPath else null;
    ageKey = c.config.sops.age.keyFile or null;
  }) (removeAttrs cs [ "live" ])' >"$tmp/systems.json"
nix eval --json "$flake#homeConfigurations" --apply '
  builtins.mapAttrs (_: h: { out = h.activationPackage.outPath; drv = h.activationPackage.drvPath; })' \
  >"$tmp/homes.json" 2>/dev/null || printf '{}' >"$tmp/homes.json"

jq -r '.[] | .toplevel.out, (.disko.out // empty)' "$tmp/systems.json" >"$tmp/paths"
jq -r '.[].out' "$tmp/homes.json" >>"$tmp/paths"
printf '==> Building %s store paths (and their closures)\n' "$(wc -l <"$tmp/paths")"
# shellcheck disable=SC2046 # One installable per word, store paths have no whitespace
nix build --no-link $(jq -r '.[] | .toplevel.drv, (.disko.drv // empty) | . + "^*"' "$tmp/systems.json") \
  $(jq -r '.[].drv + "^*"' "$tmp/homes.json")

printf '==> Copying closures to %s\n' "$dest"
# shellcheck disable=SC2046
nix copy --to "$store" $(cat "$tmp/paths")
printf '==> Archiving flake sources & inputs\n'
nix flake archive --json --to "$store" "$flake" >"$tmp/archive.json"

# Manifests, read by the offline install steps of the README
jq -r 'to_entries[] | .value as $v | [.key, $v.toplevel.out, $v.disko.out // "-", $v.device // "-", $v.persist // "-", $v.ageKey // "-"]
  | join(" ")' "$tmp/systems.json" >"$dest/systems"
jq -r 'to_entries[] | "\(.key) \(.value.out)"' "$tmp/homes.json" >"$dest/homes"
jq -r '.path' "$tmp/archive.json" >"$dest/flake"

if $prune; then
  printf '==> Pruning paths no longer referenced\n'
  jq -r '.. | .path? // empty' "$tmp/archive.json" >>"$tmp/paths"
  # shellcheck disable=SC2046
  nix path-info --recursive $(cat "$tmp/paths") | sed 's|^/nix/store/||; s|-.*||' | sort -u >"$tmp/keep"
  for narinfo in "$dest"/*.narinfo; do
    [ -e "$narinfo" ] || continue
    hash=$(basename "$narinfo" .narinfo)
    grep -qx "$hash" "$tmp/keep" && continue
    nar=$(sed -n 's/^URL: //p' "$narinfo")
    rm -f "$narinfo" "${nar:+$dest/$nar}"
  done
fi

printf '==> Done: %s (%s)\n' "$dest" "$(du -sh "$dest" | cut -f1)"
cat "$dest/systems" "$dest/homes"
