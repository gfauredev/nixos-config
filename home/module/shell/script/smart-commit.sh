#!/bin/sh

set -eu

if [ "$#" -gt 0 ]; then
  # printf '%s\n' "$*" | commitlint &&
  if ! git diff --cached --quiet; then
    git commit --message "$*"
  else
    git commit --all --message "$*"
  fi
else
  # Amend if current branch HEAD is unpushed
  if [ -n "$(git log --not --remotes -1 HEAD 2>/dev/null || true)" ]; then
    if ! git diff --cached --quiet; then
      git commit --amend --no-edit
    else
      git commit --amend --all --no-edit
    fi
  else
    if git diff --cached --quiet; then
      git add --all
    fi
    gitmoji commit # Interactively select an emoji commit message
  fi
fi
