#!/bin/sh
# Refresh the pinned Chrome Web Store extensions lock for ungoogled-chromium, which can neither
# reach the Web Store nor auto-update: resolve each ID's latest CRX, read its manifest, hash it
# Usage: chromium-extensions-update [LOCK_FILE] (default: home/module/web/chromium-extension.json)
set -eu

lock="${1:-home/module/web/chromium-extension.json}"
prodversion="${CHROMIUM_PRODVERSION:-999.0}"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

printf '{\n' >"$tmp/lock.json"
first=true
for id in $(jq -r 'keys[]' "$lock"); do
  url=$(curl -fsSL -o "$tmp/ext.crx" -w '%{url_effective}' \
    "https://clients2.google.com/service/update2/crx?response=redirect&acceptformat=crx3&prodversion=${prodversion}&x=id%3D${id}%26installsource%3Dondemand%26uc")
  # CRX3: "Cr24" magic, u32 format version, u32 LE header length, header, then a plain ZIP archive
  header_len=$(od -An -tu4 -j8 -N4 "$tmp/ext.crx" | tr -d ' ')
  tail -c +$((12 + header_len + 1)) "$tmp/ext.crx" >"$tmp/ext.zip"
  unzip -p "$tmp/ext.zip" manifest.json >"$tmp/manifest.json"
  version=$(jq -r .version "$tmp/manifest.json")
  name=$(jq -r .name "$tmp/manifest.json")
  case "$name" in # Localized name: resolve from _locales
  __MSG_*)
    key=$(printf '%s' "$name" | sed 's/^__MSG_\(.*\)__$/\1/')
    locale=$(jq -r '.default_locale // "en"' "$tmp/manifest.json")
    name=$(unzip -p "$tmp/ext.zip" "_locales/$locale/messages.json" |
      jq -r --arg k "$key" 'to_entries[] | select(.key | ascii_downcase == ($k | ascii_downcase)) | .value.message' |
      head -n1)
    ;;
  esac
  hash="sha256-$(openssl dgst -sha256 -binary "$tmp/ext.crx" | base64 -w0)"
  # Same file: keep its URL, whose token changes from time to time
  url=$(jq -r --arg id "$id" --arg hash "$hash" --arg url "$url" 'if .[$id].hash == $hash then .[$id].url else $url end' "$lock")
  printf '%s %s (%s)\n' "$id" "$name" "$version" >&2
  $first || printf ',\n' >>"$tmp/lock.json"
  first=false
  jq -n --arg id "$id" --arg name "$name" --arg version "$version" --arg url "$url" --arg hash "$hash" \
    '{($id): {name: $name, version: $version, url: $url, hash: $hash}}' | jq -c . | sed 's/^{//; s/}$//' >>"$tmp/lock.json"
done
printf '\n}\n' >>"$tmp/lock.json"
jq -S . "$tmp/lock.json" >"$lock"
