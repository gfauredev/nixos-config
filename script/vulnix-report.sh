#!/bin/sh
# Markdown report of a `vulnix --json` output: packages with high or critical advisories (CVSS 7+), worst first, but the
# ones Nixpkgs patches: vulnix misses most, so look for their identifiers in the derivations (usually named after them)
# Usage: vulnix-report.sh FILE
set -eu
patched=$(jq -r '.[].derivation' "$1" | sort -u | while read -r drv; do
  if [ -r "$drv" ]; then
    grep -oE 'CVE-[0-9]{4}-[0-9]+' "$drv" | sort -u | jq -R . | jq -s --arg drv "$drv" '{($drv): .}'
  fi
done | jq -s 'add // {}')
jq -r --argjson patched "$patched" '
  map(. as $entry | {
    package: .name,
    high: ((.cvssv3_basescore // {}) | to_entries
      | map(select(.value >= 7 and (.key | IN(($patched[$entry.derivation] // [])[]) | not)))
      | sort_by(-.value))
  })
  | map(select(.high != [])) | unique_by(.package) | sort_by(-.high[0].value)
  | "\(length) packages with high or critical advisories (CVSS 7+), not counting the ones Nixpkgs patches.",
    "Matched by name and version, so some may not apply.",
    "",
    if . == [] then empty else
      "| Package | Worst CVSS | Advisories |",
      "| --- | --- | --- |",
      (.[] | "| \(.package) | \(.high[0].value) | \(
        [.high[:8][] | "[\(.key)](https://nvd.nist.gov/vuln/detail/\(.key))"] | join(", ")
      )\(if (.high | length) > 8 then ", and \((.high | length) - 8) more" else "" end) |")
    end
' "$1"
