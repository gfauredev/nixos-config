#!/bin/sh
# Scan the runtime closures of store paths with vulnix, and print the Markdown report of vulnix-report.sh. Run by ci.yml &
# weekly.yml. Tries again when it fails, usually because the NVD, which it downloads the advisories from, timed out
# Usage: vulnix-scan.sh STORE_PATH...
set -eu
json=$(mktemp)
trap 'rm -f "$json"' EXIT
attempts=4
i=1
while :; do
  # Runtime dependencies only (--closure). Exits with 2 when it finds something
  status=0
  nix run .#vulnix -- --closure --json "$@" >"$json" || status=$?
  case "$status" in 0 | 2) break ;; esac
  if [ "$i" -ge "$attempts" ]; then
    echo "::warning::vulnix failed $attempts times (status $status), there is no vulnerability report" >&2
    echo "vulnix failed with status $status, no report"
    exit 1
  fi
  sleep "$((i * ${VULNIX_RETRY_DELAY:-30}))"
  i=$((i + 1))
done
"$(dirname "$0")/vulnix-report.sh" "$json"
