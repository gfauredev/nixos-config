#!/bin/sh
# Update flake.lock on the `update` branch, one commit ahead of main, then start its CI (ci.yml), which reports and fills
# the binary cache. Run by weekly.yml on a clean checkout of main, with GH_TOKEN & the variables of GitHub Actions
# Commits through the API: signed by GitHub, no Git credentials
set -eu
branch=update
repo="repos/$GITHUB_REPOSITORY"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

nix flake update 2>"$tmp/changes" || {
  cat "$tmp/changes" >&2
  exit 1
}
if git diff --quiet -- flake.lock; then
  echo "::notice::flake.lock is already up to date"
  exit 0
fi
main=$(git rev-parse HEAD)

# Commits pushed on the branch by someone else (e.g. to fix a build) must not be overwritten
exists=false
if gh api "$repo/git/ref/heads/$branch" >/dev/null 2>&1; then
  exists=true
  others=$(gh api "$repo/compare/$main...$branch" \
    --jq '[.commits[] | select(.author.login != "github-actions[bot]")] | length')
  if [ "$others" -gt 0 ]; then
    echo "::error::$branch holds commits made by hand: merge or delete it first"
    exit 1
  fi
fi

base64 -w0 flake.lock >"$tmp/lock"
blob=$(jq -n --rawfile content "$tmp/lock" '{$content, encoding: "base64"}' |
  gh api "$repo/git/blobs" --input - --jq .sha)
tree=$(jq -n --arg base "$(git rev-parse "$main^{tree}")" --arg sha "$blob" \
  '{base_tree: $base, tree: [{path: "flake.lock", mode: "100644", type: "blob", $sha}]}' |
  gh api "$repo/git/trees" --input - --jq .sha)
# Same message as `nix flake update --commit-lock-file`
{
  printf 'flake.lock: Update\n\nFlake lock file updates:\n\n'
  grep -vE '^(warning|unpacking)' "$tmp/changes" || true
} >"$tmp/message"
commit=$(jq -n --rawfile message "$tmp/message" --arg tree "$tree" --arg main "$main" '{$message, $tree, parents: [$main]}' |
  gh api "$repo/git/commits" --input - --jq .sha)
if "$exists"; then
  gh api -X PATCH "$repo/git/refs/heads/$branch" -f sha="$commit" -F force=true >/dev/null
else
  gh api "$repo/git/refs" -f ref="refs/heads/$branch" -f sha="$commit" >/dev/null
fi

gh workflow run ci.yml --ref "$branch" # Pushes made with GITHUB_TOKEN don't start it
url="$GITHUB_SERVER_URL/$GITHUB_REPOSITORY"
{
  printf '### flake.lock updated on the %s branch\n\n' "$branch"
  printf '[Changes](%s/compare/main...%s), [checks, builds & vulnerability reports](%s/actions/workflows/ci.yml?query=branch%%3A%s)\n' \
    "$url" "$branch" "$url" "$branch"
} >>"$GITHUB_STEP_SUMMARY"
