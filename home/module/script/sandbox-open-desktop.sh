#!/bin/sh
# symlinkJoin postBuild of withFileLauncher (../document.nix), sourced by the stdenv builder: point the NixPak app's
# desktop entries at $LAUNCHER (script/sandbox-open.sh wrapper), which binds the opened file into the sandbox
# shellcheck disable=SC2154 # $out is set by the stdenv builder
# NixPak may link share/ straight into the store: turn it into a writable symlink tree
for dir in "$out/share" "$out/share/applications"; do
  if [ -L "$dir" ]; then
    target=$(readlink -f "$dir")
    rm "$dir"
    cp -rs --no-preserve=mode "$target/." "$dir"
  fi
done
for desktop in "$out"/share/applications/*.desktop; do
  [ -f "$(readlink -f "$desktop")" ] || continue # Not an entry (NixPak's /dev/null for a renamed one)
  cp --remove-destination "$(readlink -f "$desktop")" "$desktop"
  chmod u+w "$desktop"
  sed -i -e "s|^Exec=[^ ]*|Exec=$LAUNCHER|" -e "s|^TryExec=.*|TryExec=$LAUNCHER|" "$desktop"
done
