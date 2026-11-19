#!/bin/sh

if [ -n "$*" ]; then
  # echo "$*" | $COMMITLINT_CMD &&
  git commit --all --message "$*"
else
  # Amend if current branch HEAD is unpushed
  if [ -n "$(git log --not --remotes -1 HEAD)" ]; then
    git commit --amend --all --no-edit
  else
    # git commit --all
    git add --all
    gitmoji commit # Interactively select an emoji commit message
    # $COMMITLINT_CMD || git reset HEAD^
  fi
fi
