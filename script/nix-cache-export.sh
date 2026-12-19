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
  printf 'Writes DIR/systems (NAME TOPLEVEL DISKO DEVICE PERSIST AGEKEY, - when none), DIR/facts/NAME.json\n'
  printf '(system.build.installFacts), DIR/homes (NAME ACTIVATION) & DIR/flake (source path), read by the live ISO\n'
  printf 'guided installer (cfg) and the README offline steps.\n'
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
  cs: let p = d: { out = d.outPath; drv = d.drvPath; }; in builtins.mapAttrs (_: c: let b = c.config.system.build; in
    { inherit (b.installFacts) device persist ageKey; facts = b.installFacts; toplevel = p b.toplevel;
      disko = if b.installFacts.disko && b ? diskoScript then p b.diskoScript else null;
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

# NAR file of each cached path: HASH NAR (sorted), several paths with identical contents share one NAR file
list_nars() {
  find "$dest" -maxdepth 1 -name '*.narinfo' -exec awk '/^URL: / {
    h = FILENAME; sub(/.*\//, "", h); sub(/\.narinfo$/, "", h); print h, $2 }' {} + | LC_ALL=C sort
}

# Repair: a narinfo whose NAR file is missing (pruned while shared, by older versions of this script, or interrupted
# copy) makes `nix copy` skip its path forever and installs fail, drop it so its path is copied again
list_nars >"$tmp/nars"
broken=0
while read -r hash nar; do
  [ ! -e "$dest/$nar" ] || continue
  rm -f "$dest/$hash.narinfo"
  broken=$((broken + 1))
done <"$tmp/nars"
[ "$broken" -eq 0 ] || printf '==> Repairing %s cached paths whose NAR file was missing\n' "$broken"

printf '==> Copying closures to %s\n' "$dest"
# shellcheck disable=SC2046 # Never trust (possibly repaired) cached path lookups of the destination
nix copy --option narinfo-cache-positive-ttl 0 --to "$store" $(cat "$tmp/paths")
printf '==> Archiving flake sources & inputs\n'
nix flake archive --json --to "$store" "$flake" >"$tmp/archive.json"

# Manifests, read by the offline install steps of the README
jq -r 'to_entries[] | .value as $v | [.key, $v.toplevel.out, $v.disko.out // "-", $v.device // "-", $v.persist // "-", $v.ageKey // "-"]
  | join(" ")' "$tmp/systems.json" >"$dest/systems"
mkdir -p "$dest/facts"
for name in $(jq -r 'keys[]' "$tmp/systems.json"); do
  jq --arg h "$name" '.[$h].facts' "$tmp/systems.json" >"$dest/facts/$name.json"
done
jq -r 'to_entries[] | "\(.key) \(.value.out)"' "$tmp/homes.json" >"$dest/homes"
jq -r '.path' "$tmp/archive.json" >"$dest/flake"

if $prune; then
  printf '==> Pruning paths no longer referenced\n'
  jq -r '.. | .path? // empty' "$tmp/archive.json" >>"$tmp/paths"
  # shellcheck disable=SC2046
  nix path-info --recursive $(cat "$tmp/paths") | sed 's|^/nix/store/||; s|-.*||' | LC_ALL=C sort -u >"$tmp/keep"
  list_nars >"$tmp/nars"
  LC_ALL=C join -v1 "$tmp/nars" "$tmp/keep" | while read -r hash _; do rm -f "$dest/$hash.narinfo"; done
  # Only delete NAR files no kept path uses (identical contents share one NAR file)
  LC_ALL=C join "$tmp/nars" "$tmp/keep" | cut -d' ' -f2 | LC_ALL=C sort -u >"$tmp/keep-nars"
  (cd "$dest" && find nar -type f 2>/dev/null) | LC_ALL=C sort >"$tmp/all-nars"
  LC_ALL=C comm -23 "$tmp/all-nars" "$tmp/keep-nars" | while IFS= read -r nar; do rm -f "$dest/$nar"; done
fi

printf '==> Done: %s (%s)\n' "$dest" "$(du -sh "$dest" | cut -f1)"
cat "$dest/systems" "$dest/homes"
