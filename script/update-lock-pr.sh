#!/bin/sh
# Update flake.lock and open (or refresh) the pull request proposing it, then start its CI. Run by weekly.yml on a clean
# checkout of main, with GH_TOKEN & GITHUB_REPOSITORY. Commits through the API: signed by GitHub, no Git credentials
set -eu
branch=update # Its CI runs also report on the pull request and fill the binary cache (ci.yml)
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
    echo "::error::$branch holds commits made by hand: merge its pull request or delete the branch first"
    exit 1
  fi
fi

base64 -w0 flake.lock >"$tmp/lock"
blob=$(jq -n --rawfile content "$tmp/lock" '{$content, encoding: "base64"}' |
  gh api "$repo/git/blobs" --input - --jq .sha)
tree=$(jq -n --arg base "$(git rev-parse "$main^{tree}")" --arg sha "$blob" \
  '{base_tree: $base, tree: [{path: "flake.lock", mode: "100644", type: "blob", $sha}]}' |
  gh api "$repo/git/trees" --input - --jq .sha)
commit=$(jq -n --arg tree "$tree" --arg main "$main" '{message: "flake.lock: Update", $tree, parents: [$main]}' |
  gh api "$repo/git/commits" --input - --jq .sha)
if "$exists"; then
  gh api -X PATCH "$repo/git/refs/heads/$branch" -f sha="$commit" -F force=true >/dev/null
else
  gh api "$repo/git/refs" -f ref="refs/heads/$branch" -f sha="$commit" >/dev/null
fi

{
  printf 'Weekly update of the flake inputs. The CI checks it, builds every host and home with it, comments what remains '
  printf 'vulnerable below, and pushes the successful builds to the binary cache.\n\n## Inputs\n\n```\n'
  grep -v '^warning:' "$tmp/changes" | head -c 20000
  printf '\n```\n\n## Vulnerabilities in main, before this update\n\n'
  if [ -s report.md ]; then
    head -c 35000 report.md
  else
    printf 'The scan failed, see [the run](%s/%s/actions/runs/%s).\n' \
      "$GITHUB_SERVER_URL" "$GITHUB_REPOSITORY" "$GITHUB_RUN_ID"
  fi
} >"$tmp/body"
number=$(gh pr list --head "$branch" --base main --state open --json number --jq '.[0].number // empty')
if [ -n "$number" ]; then
  gh pr edit "$number" --body-file "$tmp/body"
elif ! gh pr create --head "$branch" --base main --title "flake.lock: Update" --body-file "$tmp/body"; then
  echo "::error::Allow GitHub Actions to create pull requests in Settings > Actions > General"
  exit 1
fi
gh workflow run ci.yml --ref "$branch" # Pushes & pull requests made with GITHUB_TOKEN don't start it
