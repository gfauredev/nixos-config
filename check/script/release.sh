#!/bin/sh
# Unit tests of the SemVer release tagging script
# Usage: release.sh SCRIPT
set -eu
rel="$1"
export GIT_AUTHOR_NAME=test GIT_AUTHOR_EMAIL=test@example.com
export GIT_COMMITTER_NAME=test GIT_COMMITTER_EMAIL=test@example.com

for c in "fix: init|v0.0.1" "feat: init|v0.1.0" "feat(scope)!: init|v1.0.0"; do
  msg=${c%|*}
  want=${c#*|}
  d="$TMPDIR/init-$want"
  git init -q "$d"
  git -C "$d" commit -q --allow-empty -m "$msg"
  got=$(sh "$rel" -C "$d" --dry-run)
  [ "$got" = "$want" ] || {
    echo "FAIL init $msg: got $got want $want" >&2
    exit 1
  }
done

r="$TMPDIR/prog"
git init -q "$r"
git -C "$r" commit -q --allow-empty -m "feat: start"
sh "$rel" -C "$r"
[ "$(git -C "$r" tag --points-at HEAD)" = "v0.1.0" ]
sh "$rel" -C "$r"
[ "$(git -C "$r" tag --points-at HEAD | wc -l)" -eq 1 ]

git -C "$r" tag live-iso-20261222-195327-deadbee
git -C "$r" commit -q --allow-empty -m "style: bare names"
sh "$rel" -C "$r"
[ "$(git -C "$r" tag --points-at HEAD)" = "v0.1.1" ]

git -C "$r" commit -q --allow-empty -m "feat(sops): secret option"
git -C "$r" commit -q --allow-empty -m "fix: typo"
sh "$rel" -C "$r"
[ "$(git -C "$r" tag --points-at HEAD)" = "v0.2.0" ]

git -C "$r" tag -a v0.9.0 -m v0.9.0
git -C "$r" tag -a v0.10.0 -m v0.10.0
git -C "$r" commit -q --allow-empty -m "docs: readme"
sh "$rel" -C "$r"
[ "$(git -C "$r" tag --points-at HEAD)" = "v0.10.1" ]

git -C "$r" commit -q --allow-empty -m "refactor(sops)!: rename"
sh "$rel" -C "$r"
[ "$(git -C "$r" tag --points-at HEAD)" = "v1.0.0" ]

git -C "$r" commit -q --allow-empty -m "chore: drop legacy" -m "BREAKING CHANGE: removed"
sh "$rel" -C "$r"
[ "$(git -C "$r" tag --points-at HEAD)" = "v2.0.0" ]
[ "$(git -C "$r" cat-file -t v2.0.0)" = "tag" ]
