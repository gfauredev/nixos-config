#!/bin/sh
# Tag HEAD with the next SemVer version from Conventional Commits since the last one: major for breaking changes, minor
# for feat, else patch
# Usage: release [-C DIR] [-n|--dry-run]
set -eu

dry_run=false
while [ "$#" -gt 0 ]; do
  case "$1" in
  -C)
    cd "$2"
    shift
    ;;
  -n | --dry-run) dry_run=true ;;
  *)
    printf 'Usage: release [-C DIR] [-n|--dry-run]\n' >&2
    exit 2
    ;;
  esac
  shift
done

semver='v[0-9]*.[0-9]*.[0-9]*' # Not the live-iso-* tags
current=$(git tag --points-at HEAD --list "$semver")
if [ -n "$current" ]; then
  printf 'release: HEAD is already tagged %s\n' "$current" >&2
  exit 0
fi
set -- --always --tag.mode current
if [ -n "$(git tag --merged HEAD --list "$semver")" ]; then
  set -- "$@" --tag.pattern "$semver" # Fails without any matching tag
fi
next=$(svu next "$@")
if [ "$dry_run" = true ]; then
  printf '%s\n' "$next"
else
  git tag -a "$next" -m "$next"
  printf 'release: tagged %s\n' "$next"
fi
