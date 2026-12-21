#!/bin/sh
# Clone or fast-forward a Nix config Git repository during Home Manager activation (best-effort: never fails activation).
# Usage: pull-config-repo <dir> <url>
set -eu

dir="$1"
url="$2"

git_run() {
  secs="$1"
  shift
  timeout "$secs" env \
    GIT_SSH_COMMAND="ssh -o ConnectTimeout=5 -o BatchMode=yes" \
    GIT_TERMINAL_PROMPT=0 \
    git "$@"
}

if [ ! -e "$dir" ]; then
  if ! git_run 8 ls-remote --exit-code "$url" HEAD >/dev/null 2>&1; then
    printf 'pull-config-repo: %s unreachable (or missing auth), skipping clone into %s\n' "$url" "$dir" >&2
    exit 0
  fi
  (umask 077 && mkdir -p "$(dirname "$dir")")
  if ! git_run 120 clone "$url" "$dir"; then
    rm -rf "$dir"
    printf 'pull-config-repo: clone of %s into %s failed, skipping\n' "$url" "$dir" >&2
    exit 0
  fi
  if [ -f "$dir/.gitmodules" ]; then
    git_run 120 -C "$dir" submodule update --init --recursive ||
      printf 'pull-config-repo: warning: submodule init in %s failed\n' "$dir" >&2
  fi
  exit 0
fi

if [ ! -e "$dir/.git" ]; then
  printf 'pull-config-repo: %s exists and is not a Git repository, skipping\n' "$dir" >&2
  exit 0
fi

# Never touch a dirty working tree, detached HEAD, branch without upstream, or in-progress merge/rebase
git_dir=$(git -C "$dir" rev-parse --git-dir 2>/dev/null || true)
[ -n "$git_dir" ] || exit 0
case "$git_dir" in
/*) ;;
*) git_dir="$dir/$git_dir" ;;
esac
if [ -d "$git_dir/rebase-merge" ] || [ -d "$git_dir/rebase-apply" ] || [ -f "$git_dir/MERGE_HEAD" ] || [ -f "$git_dir/CHERRY_PICK_HEAD" ]; then
  exit 0
fi
if ! git -C "$dir" rev-parse --abbrev-ref --symbolic-full-name '@{upstream}' >/dev/null 2>&1; then
  exit 0
fi
if [ -n "$(git -C "$dir" status --porcelain --untracked-files=no 2>/dev/null)" ]; then
  exit 0
fi

before=$(git -C "$dir" rev-parse HEAD 2>/dev/null || true)
if ! git_run 15 -c pull.rebase=false -c submodule.recurse=false -C "$dir" pull --ff-only --quiet 2>/dev/null; then
  printf 'pull-config-repo: %s unreachable or not fast-forwardable, skipping pull\n' "$dir" >&2
  exit 0
fi
after=$(git -C "$dir" rev-parse HEAD 2>/dev/null || true)
if [ -n "$before" ] && [ "$before" != "$after" ] && [ -f "$dir/.gitmodules" ]; then
  git_run 60 -C "$dir" submodule update --init --recursive ||
    printf 'pull-config-repo: warning: submodule update in %s failed\n' "$dir" >&2
fi
