#!/bin/sh
# symlinkJoin postBuild of wrapIsolatedNet (../sandbox.nix), sourced by the stdenv builder with these variables:
#   WRAPPED_PKG       Package whose entrypoints are wrapped (NixPak config.env)
#   NIXPAK_SCRIPT     NixPak config.script, rewritten in .desktop Exec= lines ("" if none)
#   ISOLATED_NET_RUN  Launcher running a program in a pasta user+netns with LAN/loopback egress blocked
#   DASH              POSIX shell interpreter of the generated wrappers
# shellcheck disable=SC2154 # $out is set by the stdenv builder

# lndir keeps symlinked top-level dirs (e.g. NixPak linking share/ straight to the app) as links into
# the read-only store: turn them into real symlink trees so .desktop files and bin/ can be rewritten
for dir in "$out/share" "$out/bin"; do
  if [ -L "$dir" ]; then
    target=$(readlink -f "$dir")
    rm "$dir"
    cp -rs --no-preserve=mode "$target/." "$dir"
  fi
done

if [ -d "$out/share/applications" ]; then
  cp -rL --no-preserve=mode "$out/share/applications" "$out/share/applications.tmp"
  rm -rf "$out/share/applications"
  mv "$out/share/applications.tmp" "$out/share/applications"
  for f in "$out/share/applications"/*.desktop; do
    [ -f "$f" ] || continue
    substituteInPlace "$f" --replace-quiet "$WRAPPED_PKG" "$out"
    if [ -n "$NIXPAK_SCRIPT" ]; then
      substituteInPlace "$f" --replace-quiet "$NIXPAK_SCRIPT" "$out"
    fi
    if grep -E '^[[:space:]]*Exec=' "$f" | grep -F '/nix/store/' | grep -Fvq "$out/bin/"; then
      echo "wrapIsolatedNet: unrewritten /nix/store Exec= path in $f" >&2
      exit 1
    fi
  done
fi

if [ -d "$out/bin" ]; then
  for bin in "$out/bin"/*; do
    [ -e "$bin" ] || continue
    name=$(basename -- "$bin")
    rm -f "$bin"
    printf '#!%s\nexec '\''%s'\'' '\''%s'\'' "$@"\n' "$DASH" "$ISOLATED_NET_RUN" "$WRAPPED_PKG/bin/$name" >"$bin"
    chmod 0755 "$bin"
  done
fi
