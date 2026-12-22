#!/bin/sh
# Tag HEAD with the next SemVer version (vMAJOR.MINOR.PATCH) based on Conventional Commits since the last SemVer tag:
# - breaking change (`<type>[<scope>]!:` or `BREAKING CHANGE:` / `BREAKING-CHANGE:` footer) -> major
# - `feat[(<scope>)]:` -> minor
# - any other commit -> patch
set -eu

usage() {
  printf 'Usage: release [-C DIR] [-n|--dry-run] [DIR]\n'
  printf '  -C DIR        Run as if started in Git repository DIR (default: .)\n'
  printf '  -n, --dry-run Print the next SemVer tag without creating it\n'
  printf '  -h, --help    Show this help message\n'
}

repo="."
dry_run=false

while [ "$#" -gt 0 ]; do
  case "$1" in
  -C)
    [ "$#" -ge 2 ] || {
      usage >&2
      exit 2
    }
    repo="$2"
    shift 2
    ;;
  -n | --dry-run)
    dry_run=true
    shift
    ;;
  -h | --help)
    usage
    exit 0
    ;;
  --)
    shift
    break
    ;;
  -*)
    printf 'release: unknown option: %s\n' "$1" >&2
    usage >&2
    exit 2
    ;;
  *)
    repo="$1"
    shift
    ;;
  esac
done

if [ "$#" -gt 0 ]; then
  repo="$1"
  shift
fi

if [ "$#" -gt 0 ]; then
  usage >&2
  exit 2
fi

if ! git -C "$repo" rev-parse --verify HEAD >/dev/null 2>&1; then
  printf 'release: %s is not a Git repository with at least one commit\n' "$repo" >&2
  exit 1
fi

semver_re='^v(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)$'
last_tag=$(
  git -C "$repo" tag --merged HEAD --sort=-v:refname |
    grep -E "$semver_re" |
    head -n 1 || true
)

if [ -n "$last_tag" ]; then
  if [ "$(git -C "$repo" rev-list --count "$last_tag..HEAD")" -eq 0 ]; then
    printf 'release: no new commits since %s (HEAD is already at %s)\n' "$last_tag" "$last_tag" >&2
    exit 0
  fi
  range="$last_tag..HEAD"
  ver=${last_tag#v}
  major=${ver%%.*}
  rest=${ver#*.}
  minor=${rest%%.*}
  patch=${rest#*.}
else
  range="HEAD"
  major=0
  minor=0
  patch=0
fi

subjects=$(git -C "$repo" log --format='%s' "$range")
bodies=$(git -C "$repo" log --format='%b' "$range")

if printf '%s\n' "$subjects" | grep -Eq '^[A-Za-z0-9._-]+(\([^)]+\))?!:' ||
  printf '%s\n' "$bodies" | grep -Eq '^BREAKING[ -]CHANGE:'; then
  bump="major"
  major=$((major + 1))
  minor=0
  patch=0
elif printf '%s\n' "$subjects" | grep -Eq '^feat(\([^)]+\))?:'; then
  bump="minor"
  minor=$((minor + 1))
  patch=0
else
  bump="patch"
  patch=$((patch + 1))
fi

next_tag="v${major}.${minor}.${patch}"

if [ "$dry_run" = true ]; then
  printf 'release: %s -> %s (%s, dry-run)\n' "${last_tag:-none}" "$next_tag" "$bump" >&2
  printf '%s\n' "$next_tag"
  exit 0
fi

git -C "$repo" tag -a "$next_tag" -m "$next_tag"
printf 'release: tagged %s (%s bump from %s)\n' "$next_tag" "$bump" "${last_tag:-initial}"
