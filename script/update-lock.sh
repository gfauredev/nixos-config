#!/bin/sh
# Reset the `update` branch to main, dropping its unmerged commits, then update flake.lock and the packages pinned by hand
# (update-package.sh) on it, in at most one commit each, and start its CI (ci.yml), which reports and fills the binary
# cache. Run by weekly.yml on a clean checkout of main, with GH_TOKEN & the variables of GitHub Actions
# FORCE_AUDIT=true starts the CI and its Claude audit on main if everything is already up to date
# Commits through the API: signed by GitHub, no Git credentials
set -eu
branch=update
repo="repos/$GITHUB_REPOSITORY"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

# Start from main, even if everything turns out to be up to date
main=$(git rev-parse HEAD)
if old=$(gh api "$repo/git/ref/heads/$branch" --jq .object.sha 2>/dev/null); then
  echo "::notice::Resetting $branch from $old to main ($main)" # To recover dropped commits
  gh api -X PATCH "$repo/git/refs/heads/$branch" -f sha="$main" -F force=true >/dev/null
else
  gh api "$repo/git/refs" -f ref="refs/heads/$branch" -f sha="$main" >/dev/null
fi

# Commit files on top of $head, with the message in $tmp/message
head=$main
tree=$(git rev-parse "$main^{tree}")
commit() {
  for file in "$@"; do
    base64 -w0 "$file" >"$tmp/content"
    blob=$(jq -n --rawfile content "$tmp/content" '{$content, encoding: "base64"}' |
      gh api "$repo/git/blobs" --input - --jq .sha)
    tree=$(jq -n --arg base "$tree" --arg path "$file" --arg sha "$blob" \
      '{base_tree: $base, tree: [{$path, mode: "100644", type: "blob", $sha}]}' |
      gh api "$repo/git/trees" --input - --jq .sha)
  done
  head=$(jq -n --rawfile message "$tmp/message" --arg tree "$tree" --arg parent "$head" \
    '{$message, $tree, parents: [$parent]}' | gh api "$repo/git/commits" --input - --jq .sha)
}

nix flake update 2>"$tmp/changes" || {
  cat "$tmp/changes" >&2
  exit 1
}
if ! git diff --quiet -- flake.lock; then
  # Same message as `nix flake update --commit-lock-file`
  {
    printf 'flake.lock: Update\n\nFlake lock file updates:\n\n'
    grep -vE '^(warning|unpacking)' "$tmp/changes" || true
  } >"$tmp/message"
  commit flake.lock
fi

# Without the token, which it doesn't need. A failure doesn't prevent the update of flake.lock
if env -u GH_TOKEN "$(dirname "$0")/update-package.sh" >"$tmp/packages"; then
  files=$(git diff --name-only -- home package)
  if [ -n "$files" ]; then
    {
      printf 'chore: update pinned packages\n\n'
      cat "$tmp/packages"
    } >"$tmp/message"
    # shellcheck disable=SC2086 # No whitespace in the names of our files
    commit $files
  fi
else
  echo "::warning::Could not update the pinned packages"
fi

if [ "$head" = "$main" ]; then
  echo "::notice::Everything is already up to date"
  if [ "${FORCE_AUDIT:-false}" = true ]; then
    gh workflow run ci.yml --ref main -f audit=true # Same commit as update, but not reported as an update
  fi
  exit 0
fi
gh api -X PATCH "$repo/git/refs/heads/$branch" -f sha="$head" >/dev/null # Fast-forward

gh workflow run ci.yml --ref "$branch" # Pushes made with GITHUB_TOKEN don't start it
url="$GITHUB_SERVER_URL/$GITHUB_REPOSITORY"
{
  printf '### Updates on the %s branch\n\n' "$branch"
  printf '[Changes](%s/compare/main...%s), [checks, builds & vulnerability reports](%s/actions/workflows/ci.yml?query=branch%%3A%s)\n' \
    "$url" "$branch" "$url" "$branch"
} >>"$GITHUB_STEP_SUMMARY"
