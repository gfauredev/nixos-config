#!/bin/sh
set -eu
# Ease management of Nix system and home configurations flakes, supporting both
# sibling private/ & public/ repositories (with public as a flake input of private)
# and standalone single-repository checkouts.
commit_msg=''  # Message to be constructed with remaining arguments
commit_type='' # Type of commit, new feature, bugfix…
has_subflake=false
is_submodule=false
ROOT_DIR="${ROOT_DIR:-$PWD}"
PRIVATE_DIR="${PRIVATE_DIR:-$ROOT_DIR/private}"
PUBLIC_DIR="${PUBLIC_DIR:-$ROOT_DIR/public}"
SUBFLAKE_INPUT="${SUBFLAKE_INPUT:-public}"
TOPLEVEL_DIR=""
SUBFLAKE_DIR=""
SUBFLAKE_OVERRIDE=""
EDIT_DIR=""
UPDATE_BRANCH="${CFG_UPDATE_BRANCH:-update}" # Branch of origin with CI-built input updates (script/update-lock.sh)
# GitHub Actions CI building & pushing to the binary cache (.github/workflows/ci.yml), waited for by `ci`
CI_REPO="${CFG_CI_REPO:-}"                          # owner/repo, defaults to the built repository’s GitHub origin
CI_WORKFLOW="${CFG_CI_WORKFLOW:-ci.yml}"            # Workflow file name
CI_TIMEOUT="${CFG_CI_TIMEOUT:-2700}"                # Max seconds to wait for a CI job (successful runs average 14 min)
CI_MIN_DURATION="${CFG_CI_MIN_DURATION:-420}"       # Successful runs never take less, so no polling before then
CI_START_TIMEOUT="${CFG_CI_START_TIMEOUT:-300}"     # Max seconds for a run to appear (none if only CI-ignored files changed)
CI_JOB_PREFIX="Build "                              # Build job name: "Build (<target>)" (or legacy "Build <target>")
CI_PUSH_STEP="Push verified build output to Cachix" # Step name in the build job
CI_DIR=""
CI_SHA=""
CI_RUN_ID=""
CI_RUN_READY=0 # Epoch before which the run cannot have succeeded (start + CI_MIN_DURATION)
CI_API=""
INHIBIT_PID=""
SUDO_KEEPALIVE_PID=""
STTY_SAVE=""

_inhibit_start() {
  if command -v systemd-inhibit >/dev/null 2>&1; then
    # handle-lid-switch: logind's LidSwitchIgnoreInhibited=yes ignores plain sleep locks for the lid
    systemd-inhibit --what="shutdown:sleep:handle-lid-switch" --who="cfg" --why="Configuring" --mode="block" \
      tail --pid=$$ -f /dev/null &
    INHIBIT_PID=$!
  fi
}

_inhibit_stop() {
  if [ -n "$INHIBIT_PID" ]; then
    kill "$INHIBIT_PID" 2>/dev/null || true
    wait "$INHIBIT_PID" 2>/dev/null || true
    INHIBIT_PID=""
  fi
}

_sudo_keepalive_start() {
  if [ -z "$SUDO_KEEPALIVE_PID" ]; then
    sudo -v
    (
      while kill -0 "$$" 2>/dev/null; do
        sleep 60
        sudo -n -v 2>/dev/null || exit 0
      done
    ) >/dev/null 2>&1 </dev/null &
    SUDO_KEEPALIVE_PID=$!
  fi
}

_sudo_keepalive_stop() {
  if [ -n "$SUDO_KEEPALIVE_PID" ]; then
    kill "$SUDO_KEEPALIVE_PID" 2>/dev/null || true
    wait "$SUDO_KEEPALIVE_PID" 2>/dev/null || true
    SUDO_KEEPALIVE_PID=""
  fi
}

_cleanup() {
  if [ -n "$STTY_SAVE" ]; then stty "$STTY_SAVE" 2>/dev/null || true; fi
  _sudo_keepalive_stop
  _inhibit_stop
  return 0
}

trap _cleanup EXIT
trap 'exit 130' INT TERM HUP

show_help() {
  echo "Default: edit the configuration and amend or commit changes (pass r/s to rebuild)."
  echo "Defined arguments can be passed in any order before a commit message."
  echo
  echo "- c[d] [sub]: Open the default shell ($SHELL) in the flake config dir (or subdir)."
  echo "- l[og]:      Display Git logs and status of the configuration’s repo(s)."
  echo "- p[ush]:     Push the Git repositories after successful rebuild."
  echo "- release|iso: Tag HEAD with the next SemVer version (triggers ISO CD on push)."
  echo
  echo "- re[build]:  Rebuild home config with nh home without opening the editor."
  echo "- s[ystem]:   Rebuild the NixOS system with nh os (asks sudo)."
  echo "- u[pdate]:   Update every flake inputs (don’t edit the configuration)."
  echo "              Merges origin’s $UPDATE_BRANCH branch instead, if it is only ahead of the default one."
  echo "- loc[al]:    Evaluate local public repo via --override-input without pushing."
  echo "- offl[ine]:  Full offline rebuild (--offline + --override-input + no fetch/push)."
  echo "- ci:         Push the CI-built (public) repo first, then wait for its GitHub CI to push"
  echo "              nixos-hosts (before s) and home-hosts (before r) to the binary cache."
  echo
  echo "- [--]h[elp]: Show this help message (and exit)."
  echo
  echo "Power state change (last argument supersedes if several):"
  echo "  - [power]off: Turn computer off after all actions."
  echo "  - [re]boot:   Reboot computer after all actions."
  echo "  - sleep|sus:  Suspend computer after all actions."
  echo
  echo "Any remaining argument is appended to the Git commit message,"
  echo "and thus indicates that the configuration should be edited."
}

# Stylized (italic and bold) printing for state change and config information
emph() {
  printf '\033[3m' # Start italic
}
strong() {
  printf '\033[1m' # Start bold
}
regular() {
  printf '\033[0m' # Standard text, remove any style
}

repo_label() {
  if [ "$has_subflake" = true ] && [ "$1" = "$SUBFLAKE_DIR" ]; then
    printf '%s' "$SUBFLAKE_INPUT"
  else
    printf 'top-level'
  fi
}

# Local subflake override URL: git+file (not path:) so only Git-tracked files reach the
# world-readable Nix store (never .git, untracked scratch or gitignored private files)
# @param 1 directory containing the subflake Git repository
subflake_git_url() {
  printf 'git+file://%s' "$(cd -- "$1" && pwd -P)"
}

# Track new (non-ignored) subflake files without staging their content, so the
# git+file override sees them like path: did, while gitignored files stay out
stage_subflake_new_files() {
  git -C "$SUBFLAKE_DIR" add --intent-to-add -- . || return
}

# Detect sibling private/ + public/, legacy submodule, or standalone checkout layout
detect_layout() {
  if [ -d "$PRIVATE_DIR" ] && [ -e "$PRIVATE_DIR/.git" ] &&
    [ -d "$PUBLIC_DIR" ] && [ -e "$PUBLIC_DIR/.git" ]; then
    has_subflake=true
    is_submodule=false
    TOPLEVEL_DIR="$PRIVATE_DIR"
    SUBFLAKE_DIR="$PUBLIC_DIR"
    EDIT_DIR="$ROOT_DIR"
    SUBFLAKE_OVERRIDE=$(subflake_git_url "$PUBLIC_DIR")
  elif [ -e "$ROOT_DIR/.git" ] && [ -d "$PUBLIC_DIR" ] && [ -e "$PUBLIC_DIR/.git" ]; then
    has_subflake=true
    is_submodule=true
    TOPLEVEL_DIR="$ROOT_DIR"
    SUBFLAKE_DIR="$PUBLIC_DIR"
    EDIT_DIR="$ROOT_DIR"
    SUBFLAKE_OVERRIDE=$(subflake_git_url "$PUBLIC_DIR")
  elif [ -e "$ROOT_DIR/.git" ] && [ -f "$ROOT_DIR/flake.nix" ]; then
    TOPLEVEL_DIR="$ROOT_DIR"
    EDIT_DIR="$ROOT_DIR"
  elif [ -e "$PRIVATE_DIR/.git" ] && [ -f "$PRIVATE_DIR/flake.nix" ]; then
    TOPLEVEL_DIR="$PRIVATE_DIR"
    EDIT_DIR="$PRIVATE_DIR"
  elif [ -e "$PUBLIC_DIR/.git" ] && [ -f "$PUBLIC_DIR/flake.nix" ]; then
    TOPLEVEL_DIR="$PUBLIC_DIR"
    EDIT_DIR="$PUBLIC_DIR"
  else
    printf 'cfg: no Nix flake Git repository found in %s (checked %s and %s)\n' \
      "$ROOT_DIR" "$PRIVATE_DIR" "$PUBLIC_DIR" >&2
    exit 1
  fi
}

# Show configuration Git logs and status
public_logs_status() {
  if [ "$has_subflake" = true ]; then
    strong
    printf '=== %s (%s) ===\n' "$SUBFLAKE_INPUT" "$SUBFLAKE_DIR"
    regular
    git -C "$SUBFLAKE_DIR" log -n 20 --oneline || exit
    git -C "$SUBFLAKE_DIR" status || exit
    strong
    printf '\n=== top-level (%s) ===\n' "$TOPLEVEL_DIR"
    regular
    git -C "$TOPLEVEL_DIR" log -n 20 --oneline || exit
    git -C "$TOPLEVEL_DIR" status || exit
  else
    git -C "$TOPLEVEL_DIR" log -n 20 --oneline || exit
    git -C "$TOPLEVEL_DIR" status || exit
  fi
}

# Run git with a bounded timeout, never prompting (works behind ICMP-blocking firewalls)
git_timeout() {
  seconds="$1"
  shift
  timeout "$seconds" env GIT_SSH_COMMAND="ssh -o ConnectTimeout=5 -o BatchMode=yes" GIT_TERMINAL_PROMPT=0 \
    git "$@"
}

# Fetch a Git repository’s remotes with a bounded timeout, without its submodules
# Return 1 with the reason when it times out or fails
fetch_one_repo() {
  repo="$1"
  label=$(repo_label "$repo")
  emph
  printf '%s: Fetch latest changes (timeout 10s)\n' "$label"
  regular
  if git_timeout 10 -C "$repo" fetch --all --recurse-submodules=no; then
    return 0
  else
    status=$?
  fi
  if [ "$status" -eq 124 ]; then
    printf '%s: Fetch timed out after 10s\n' "$label" >&2
  else
    printf '%s: Fetch failed (exit %s)\n' "$label" "$status" >&2
  fi
  return 1
}

# Fetch the submodules missing the commit that the repository’s upstream branch records for them
# Their remotes don’t matter to the build, so a failure only warns (never enables offline mode)
fetch_needed_submodules() {
  repo="$1"
  label=$(repo_label "$repo")
  [ -f "$repo/.gitmodules" ] || return 0
  upstream=$(git -C "$repo" rev-parse --verify --quiet '@{upstream}' 2>/dev/null || true)
  [ -n "$upstream" ] || return 0
  entries=$(git -C "$repo" ls-tree -r --format='%(objecttype) %(objectname) %(path)' "$upstream" 2>/dev/null) ||
    return 0
  printf '%s\n' "$entries" |
    while read -r type sha path; do
      [ "$type" = commit ] || continue
      # Uninitialized submodules aren’t checked out, so they have nothing to fetch into
      [ -e "$repo/$path/.git" ] || continue
      git -C "$repo/$path" cat-file -e "$sha^{commit}" 2>/dev/null && continue
      printf '%s: Fetch submodule %s for %.7s (timeout 10s)\n' "$label" "$path" "$sha"
      if ! git_timeout 10 -C "$repo/$path" fetch --all --quiet; then
        printf '%s: WARN could not fetch submodule %s, it lacks %.7s\n' "$label" "$path" "$sha" >&2
      fi
    done
}

# Fetch top-level and (in sibling mode) public repository; auto-enable offline mode if unreachable
fetch_repos() {
  fetch_failed=false
  if fetch_one_repo "$TOPLEVEL_DIR"; then
    fetch_needed_submodules "$TOPLEVEL_DIR"
  else
    fetch_failed=true
  fi
  if [ "$has_subflake" = true ] && [ "$is_submodule" = false ]; then
    if fetch_one_repo "$SUBFLAKE_DIR"; then
      fetch_needed_submodules "$SUBFLAKE_DIR"
    else
      fetch_failed=true
    fi
  fi
  if [ "$fetch_failed" = true ]; then
    emph
    printf 'Remote not reachable or fetch timed out, enabling offline/local mode (--offline --override-input)\n'
    regular
    local_mode=true
    offline_mode=true
  fi
}

# Set default_branch to the server’s default branch, or nothing if it cannot be determined
# @param 1 directory containing Git repository
find_default_branch() {
  default_branch=$(git -C "$1" symbolic-ref refs/remotes/origin/HEAD 2>/dev/null || true)
  # If origin/HEAD is missing locally, try querying origin with a short timeout (don't fail offline)
  if [ -z "$default_branch" ] && [ "$offline_mode" = false ]; then
    echo "Querying 'origin', local cache missing default branch ref" >&2
    timeout 5 env GIT_SSH_COMMAND="ssh -o ConnectTimeout=3 -o BatchMode=yes" \
      git -C "$1" remote set-head origin --auto >/dev/null 2>&1 || true
    default_branch=$(git -C "$1" symbolic-ref refs/remotes/origin/HEAD 2>/dev/null || true)
  fi
  # Strip 'refs/remotes/origin/' to get just the branch name
  default_branch=${default_branch#refs/remotes/origin/}
}

ensure_default_branch() {
  repo="$1"
  label=$(repo_label "$repo")
  printf '%s: Check which branch we use to build\n' "$label"
  current_branch=$(git -C "$repo" symbolic-ref --short HEAD 2>/dev/null || true)
  if [ -z "$current_branch" ]; then
    echo "Result: Detached HEAD state (not on any branch)."
    return 1
  fi
  find_default_branch "$repo"
  if [ -z "$default_branch" ]; then
    echo "WARN: Cannot determine remote default branch (offline or no 'origin' remote), continuing on $current_branch" >&2
    return 0
  fi
  echo "Current branch: $current_branch"
  echo "Server default branch: $default_branch"
  if [ "$current_branch" != "$default_branch" ]; then
    printf "WARN: Not on the server’s default branch (%s), but %s!\n" \
      "$default_branch" "$current_branch"
    if [ -t 0 ]; then
      printf "Press n to cancel rebuild, any other to continue (25s timeout): "
      STTY_SAVE=$(stty -g)
      stty -icanon min 0 time 250
      res=$(dd bs=1 count=1 2>/dev/null || true)
      # Drain any remaining bytes from multi-byte escape sequences (e.g. arrow keys)
      if [ "$res" = "$(printf '\033')" ]; then
        stty -icanon min 0 time 1
        dd bs=16 count=1 >/dev/null 2>&1 || true
      fi
      stty "$STTY_SAVE"
      STTY_SAVE=""
      echo
      case "$res" in [nN]*) exit 0 ;; *) return 0 ;; esac
    fi
  fi
}

# Return 0 if the local public repo must override flake.lock (offline/local, dirty, unpushed, or locked rev mismatch)
subflake_needs_override() {
  [ "$has_subflake" = true ] || return 1
  if [ "$local_mode" = true ] || [ "$offline_mode" = true ] ||
    has_repo_changed "$SUBFLAKE_DIR" ||
    has_unpushed "$SUBFLAKE_DIR"; then
    return 0
  fi
  if [ -f "$TOPLEVEL_DIR/flake.lock" ] && command -v jq >/dev/null 2>&1; then
    locked_rev=$(jq -r --arg inp "$SUBFLAKE_INPUT" \
      '.nodes[.nodes.root.inputs[$inp] // $inp].locked.rev // empty' \
      "$TOPLEVEL_DIR/flake.lock" 2>/dev/null || true)
    local_rev=$(git -C "$SUBFLAKE_DIR" rev-parse HEAD 2>/dev/null || true)
    if [ -n "$locked_rev" ] && [ -n "$local_rev" ] && [ "$locked_rev" != "$local_rev" ]; then
      return 0
    fi
  fi
  return 1
}

# Update top-level config flake inputs (pass optional input name(s) to restrict update)
update_toplevel_inputs() {
  emph
  printf 'top-level: Update %s flake inputs%s\n' "$TOPLEVEL_DIR" "${*:+ ($*)}"
  regular
  nix flake update --flake "$TOPLEVEL_DIR" "$@"
}

# Return 0 if origin’s update branch has commits to merge, and lacks none of the default branch (server’s & local)
# Sets default_branch
# @param 1 directory containing Git repository
update_branch_ahead() {
  repo="$1"
  label=$(repo_label "$repo")
  update_ref="refs/remotes/origin/$UPDATE_BRANCH"
  git -C "$repo" rev-parse --verify --quiet "$update_ref" >/dev/null || return 1
  find_default_branch "$repo"
  if [ -z "$default_branch" ] || [ "$default_branch" = "$UPDATE_BRANCH" ]; then return 1; fi
  for base in "refs/remotes/origin/$default_branch" "refs/heads/$default_branch"; do
    # The default branch may not exist locally yet
    git -C "$repo" rev-parse --verify --quiet "$base" >/dev/null || continue
    if git -C "$repo" merge-base --is-ancestor "$update_ref" "$base"; then
      printf '%s: Nothing to merge from origin/%s\n' "$label" "$UPDATE_BRANCH"
      return 1
    elif ! git -C "$repo" merge-base --is-ancestor "$base" "$update_ref"; then
      printf '%s: origin/%s lacks commits of %s, not merging it\n' "$label" "$UPDATE_BRANCH" "${base#refs/*/}"
      return 1
    fi
  done
}

# Switch to the default branch and fast-forward it to origin’s update branch, once update_branch_ahead succeeded
# Git refuses if this would overwrite uncommitted changes
# @param 1 directory containing Git repository
merge_update_branch() {
  repo="$1"
  label=$(repo_label "$repo")
  emph
  printf '%s: Merge origin/%s into %s instead of updating flake inputs\n' "$label" "$UPDATE_BRANCH" "$default_branch"
  regular
  tracked_changes=$(git -C "$repo" status --porcelain --untracked-files=no) || return
  if [ "$(git -C "$repo" symbolic-ref --short HEAD 2>/dev/null || true)" != "$default_branch" ]; then
    git -C "$repo" switch "$default_branch" || return
  fi
  git -C "$repo" merge --ff-only "refs/remotes/origin/$UPDATE_BRANCH" || return
  # Else submodules bumped by the merged commits would look changed, and be reverted by the next commit
  if [ -f "$repo/.gitmodules" ] && [ -z "$tracked_changes" ]; then
    git_timeout 60 -C "$repo" submodule update ||
      printf '%s: WARN could not update submodules\n' "$label" >&2
  fi
}

# Update public config and top-level flake inputs (never pushes before rebuild succeeds)
# The update branch of the public (or standalone) repository is merged instead, if it is only ahead of the default one
update_subflake_inputs() {
  if [ "$offline_mode" = true ]; then
    printf 'cfg: cannot update flake inputs in offline mode\n' >&2
    return 1
  fi
  if [ "$has_subflake" = true ]; then
    if [ "$is_submodule" = true ] && [ "$local_mode" = false ]; then
      fetch_one_repo "$SUBFLAKE_DIR" || return # Not done by fetch_repos
    fi
    if update_branch_ahead "$SUBFLAKE_DIR"; then
      merge_update_branch "$SUBFLAKE_DIR" || return
    else
      emph
      printf '%s: Update flake inputs\n' "$SUBFLAKE_INPUT"
      regular
      nix flake update --flake "$SUBFLAKE_DIR" --commit-lock-file || return
    fi
    if [ "$is_submodule" = true ]; then
      update_toplevel_inputs || return
      if has_repo_changed "$TOPLEVEL_DIR" "$SUBFLAKE_DIR" flake.lock; then
        emph
        printf 'top-level: Commit updated %s submodule and flake.lock\n' "$SUBFLAKE_INPUT"
        regular
        git -C "$TOPLEVEL_DIR" add "$SUBFLAKE_DIR" flake.lock
        git -C "$TOPLEVEL_DIR" commit --message "flake.lock: update inputs"
      fi
    else
      # In sibling mode, update non-public inputs in top-level (public input is synced on push
      # after public's new lock commit is pushed; rebuilds use --override-input until then)
      other_inputs=""
      if [ -f "$TOPLEVEL_DIR/flake.lock" ] && command -v jq >/dev/null 2>&1; then
        other_inputs=$(jq -r --arg inp "$SUBFLAKE_INPUT" \
          '.nodes.root.inputs // {} | keys[] | select(. != $inp)' \
          "$TOPLEVEL_DIR/flake.lock" 2>/dev/null || true)
      fi
      if [ -n "$other_inputs" ]; then
        # shellcheck disable=SC2086
        update_toplevel_inputs $other_inputs || return
      fi
      if has_repo_changed "$TOPLEVEL_DIR" flake.lock; then
        emph
        printf 'top-level: Commit updated flake.lock\n'
        regular
        git -C "$TOPLEVEL_DIR" add flake.lock
        git -C "$TOPLEVEL_DIR" commit --message "flake.lock: update inputs"
      fi
    fi
  elif update_branch_ahead "$TOPLEVEL_DIR"; then
    merge_update_branch "$TOPLEVEL_DIR" || return
  else
    update_toplevel_inputs || return
    if has_repo_changed "$TOPLEVEL_DIR" flake.lock; then
      git -C "$TOPLEVEL_DIR" add flake.lock
      git -C "$TOPLEVEL_DIR" commit --message "flake.lock: update inputs"
    fi
  fi
}

# Return 0 if there are uncommitted changes, 1 otherwise
# @param 1 directory containing Git repository to test
# @param * optional paths to which restrict the test for changes
has_repo_changed() {
  repo_path="$1"
  shift
  [ -n "$(git -C "$repo_path" status --porcelain -- "$@")" ]
}

# Return 0 if HEAD has commits on no remote branch (--not negates every revision after it, so HEAD comes first)
# @param 1 directory containing Git repository to test
has_unpushed() {
  [ -n "$(git -C "$1" log -1 --format=%H HEAD --not --remotes 2>/dev/null || true)" ]
}

# @param 1 directory containing Git repository to commit
# @param * remaining parameters passed to Git (--amend, --message <string>)
commit_all_changes() {
  repo_path="$1"
  shift
  emph
  printf '\t❯ git -C %s add --verbose .\n' "$repo_path"
  regular
  git -C "$repo_path" add --verbose .
  if command -v gitleaks >/dev/null 2>&1; then
    emph
    printf '\t❯ gitleaks git --staged (%s)\n' "$repo_path"
    regular
    if [ -f "$repo_path/.gitleaks.toml" ]; then
      (cd "$repo_path" && gitleaks git --staged --no-banner --config .gitleaks.toml) || return
    else
      (cd "$repo_path" && gitleaks git --staged --no-banner) || return
    fi
  fi
  emph
  printf '\t❯ git -C %s commit %s\n' "$repo_path" "$*"
  regular
  git -C "$repo_path" commit --verbose "$@" || return
}

# @param 1 Git commit message
commit_all() {
  if [ "$has_subflake" = true ]; then
    emph
    ensure_default_branch "$SUBFLAKE_DIR"
    regular
    if has_repo_changed "$SUBFLAKE_DIR"; then
      emph
      printf '%s: Commit flake repository\n' "$SUBFLAKE_INPUT"
      regular
      commit_all_changes "$SUBFLAKE_DIR" --message "$1" || return
    fi
  fi
  emph
  ensure_default_branch "$TOPLEVEL_DIR"
  regular
  if has_repo_changed "$TOPLEVEL_DIR"; then
    emph
    printf 'top-level: Commit flake repository (including eventual inputs update)\n'
    regular
    commit_all_changes "$TOPLEVEL_DIR" --message "$1"
  fi
}

# Add changes made in a Git repo to the last commit, but
# - Fails (return 1) if there are no changes to be added to the last commit
# - Creates a new commit if commits are already pushed, to prevent conflicts
# @param 1 directory containing Git repo to amend
protected_amend() {
  repo="$1"
  label=$(repo_label "$repo")
  if ! has_repo_changed "$repo"; then
    emph
    printf '%s: No uncommitted changes, not amending\n' "$label"
    regular
    return 1
  fi
  if has_unpushed "$repo"; then
    emph
    printf '%s: Last commit is not pushed, amending\n' "$label"
    regular
    commit_all_changes "$repo" --amend || return
  else
    emph
    printf '%s: All commits pushed, no one to amend, create new commit instead\n' "$label"
    regular
    commit_all_changes "$repo" || return
  fi
}

# @param 1 directory containing Git repository to inspect
extract_last_commit_msg() {
  commit_msg=$(git -C "$1" log -1 --pretty=format:%s)
  commit_type="${commit_msg%%[(:]*}"
  strong
  printf '\tCommit type (edited interactively): "%s"\n' "$commit_type"
  regular
}

edit() {
  emph
  printf 'Start default text editor in %s\n' "$EDIT_DIR"
  regular
  (cd "$EDIT_DIR" && "${EDITOR:-hx}" .)
}

amend_all() {
  if [ "$has_subflake" = true ] && protected_amend "$SUBFLAKE_DIR"; then
    extract_last_commit_msg "$SUBFLAKE_DIR"
  fi
  # `|| true` treats "no changes" (exit 1) and commit/gitleaks failures identically
  protected_amend "$TOPLEVEL_DIR" || true
}

rebuild_system_cmd() {
  if [ "$power_state" = "poweroff" ] || [ "$power_state" = "reboot" ]; then
    action="boot" # Will reboot anyway
  else
    action="switch"
  fi
  if command -v nh >/dev/null 2>&1; then
    set -- os "$action" .
    if subflake_needs_override; then
      stage_subflake_new_files || return
      set -- "$@" --override-input "$SUBFLAKE_INPUT" "$SUBFLAKE_OVERRIDE" --no-write-lock-file
    fi
    if [ "$offline_mode" = true ]; then
      set -- "$@" --offline
      if ! subflake_needs_override; then
        set -- "$@" --no-write-lock-file
      fi
    fi
    emph
    printf 'NixOS system rebuild (%s): "nh %s"\n' "$TOPLEVEL_DIR" "$*"
    regular
    if ! (cd "$TOPLEVEL_DIR" && nh "$@"); then
      emph
      printf 'Failed update, exiting\n'
      regular
      return 1
    fi
  else
    set -- --flake .
    if subflake_needs_override; then
      stage_subflake_new_files || return
      set -- "$@" --override-input "$SUBFLAKE_INPUT" "$SUBFLAKE_OVERRIDE" --no-write-lock-file
    fi
    if [ "$offline_mode" = true ]; then
      set -- "$@" --offline
      if ! subflake_needs_override; then
        set -- "$@" --no-write-lock-file
      fi
    fi
    emph
    printf 'NixOS system rebuild (%s): "sudo nixos-rebuild %s %s"\n' "$TOPLEVEL_DIR" "$*" "$action"
    regular
    if ! (cd "$TOPLEVEL_DIR" && sudo nixos-rebuild "$@" "$action"); then
      emph
      printf 'Failed update, exiting\n'
      regular
      return 1
    fi
  fi
  _sudo_keepalive_stop
}

rebuild_home_cmd() {
  backup_ext="hm-backup-$(date +%Y%m%d%H%M%S)"
  if command -v nh >/dev/null 2>&1; then
    set -- home switch . -b "$backup_ext"
    if subflake_needs_override; then
      stage_subflake_new_files || return
      set -- "$@" --override-input "$SUBFLAKE_INPUT" "$SUBFLAKE_OVERRIDE" --no-write-lock-file
    fi
    if [ "$offline_mode" = true ]; then
      set -- "$@" --offline
      if ! subflake_needs_override; then
        set -- "$@" --no-write-lock-file
      fi
    fi
    emph
    printf 'Home Manager home rebuild (%s): "nh %s"\n' "$TOPLEVEL_DIR" "$*"
    regular
    (cd "$TOPLEVEL_DIR" && nh "$@") || return
  else
    set -- --flake .
    if subflake_needs_override; then
      stage_subflake_new_files || return
      set -- "$@" --override-input "$SUBFLAKE_INPUT" "$SUBFLAKE_OVERRIDE" --no-write-lock-file
    fi
    if [ "$offline_mode" = true ]; then
      set -- "$@" --offline
      if ! subflake_needs_override; then
        set -- "$@" --no-write-lock-file
      fi
    fi
    emph
    printf 'Home Manager home rebuild (%s): "home-manager %s switch -b %s"\n' "$TOPLEVEL_DIR" "$*" "$backup_ext"
    regular
    (cd "$TOPLEVEL_DIR" && home-manager "$@" switch -b "$backup_ext") || return
  fi
}

# Retention-bound GC (programs.nh.clean policy: keeps the new generation and rollbacks) in the background
# Skipped offline (would drop build inputs that can't be re-fetched) and before poweroff/reboot
gc_after_rebuild() {
  [ "$offline_mode" = true ] && return 0
  case "$power_state" in poweroff | reboot) return 0 ;; esac
  if systemctl cat nh-clean.service >/dev/null 2>&1; then
    emph
    printf 'Garbage collecting in the background (journalctl -u nh-clean)\n'
    regular
    systemctl start --no-block nh-clean.service || printf 'Could not start nh-clean.service\n' >&2
  fi
}

# Print owner/repo of a Git repository’s GitHub origin (nothing if not on GitHub)
# @param 1 directory containing Git repository
github_repo_of() {
  git -C "$1" remote get-url origin 2>/dev/null |
    sed -n -E 's#^(git@github\.com:|ssh://git@github\.com/|https://([^@/]+@)?github\.com/)([^/]+/[^/]+)/?$#\3#p' |
    sed 's#\.git$##; s#/$##'
}

# Return 0 if GitHub API requests are authenticated (gh logged in, or GITHUB_TOKEN/GH_TOKEN set)
ci_api_authenticated() {
  [ "$CI_API" = gh ] || [ -n "${GITHUB_TOKEN:-${GH_TOKEN:-}}" ]
}

# GET a GitHub REST API path, through gh when logged in, else curl (token from GITHUB_TOKEN/GH_TOKEN if set)
# @param 1 API path (without leading slash)
ci_api() {
  if [ -z "$CI_API" ]; then
    if command -v gh >/dev/null 2>&1 && gh auth token >/dev/null 2>&1; then
      CI_API=gh
    else
      CI_API=curl
    fi
  fi
  if [ "$CI_API" = gh ]; then
    gh api "$1"
  else
    # Token header read from stdin (-H @-) so it never shows in the process list
    printf '%s\n' "${GITHUB_TOKEN:-${GH_TOKEN:-}}" |
      sed -n 's/^\(..*\)$/Authorization: Bearer \1/p' |
      curl -fsSL --max-time 20 -H 'Accept: application/vnd.github+json' -H @- \
        "https://api.github.com/$1"
  fi
}

# Push the repository built by CI (public in sibling/submodule layouts) and record the commit to wait for
# Disables waiting (ci_wait=false) with a warning when CI cannot have built it
ci_prepare() {
  ci_wait=false
  [ "$ci_mode" = true ] || return 0
  if [ "$local_mode" = true ] || [ "$offline_mode" = true ]; then
    printf 'ci: local/offline mode, not waiting for CI (it does not build local changes)\n' >&2
    return 0
  fi
  if [ "$has_subflake" = true ]; then
    CI_DIR="$SUBFLAKE_DIR"
  else
    CI_DIR="$TOPLEVEL_DIR"
  fi
  label=$(repo_label "$CI_DIR")
  if [ -z "$CI_REPO" ]; then
    CI_REPO=$(github_repo_of "$CI_DIR" || true)
  fi
  if [ -z "$CI_REPO" ]; then
    printf 'ci: %s origin is not on GitHub (set CFG_CI_REPO=owner/repo), not waiting for CI\n' "$label" >&2
    return 0
  fi
  ci_branch=$(git -C "$CI_DIR" symbolic-ref --short HEAD 2>/dev/null || true)
  ci_default=$(git -C "$CI_DIR" symbolic-ref --short refs/remotes/origin/HEAD 2>/dev/null || true)
  ci_default=${ci_default#origin/}
  if [ -z "$ci_branch" ]; then
    printf 'ci: %s is in detached HEAD state, not waiting for CI\n' "$label" >&2
    return 0
  fi
  if [ -n "$ci_default" ] && [ "$ci_branch" != "$ci_default" ]; then
    printf 'ci: %s is on %s, CI only caches %s builds, not waiting for CI\n' \
      "$label" "$ci_branch" "$ci_default" >&2
    return 0
  fi
  if ! ci_api "repos/$CI_REPO/actions/workflows/$CI_WORKFLOW" >/dev/null 2>&1; then
    printf 'ci: cannot read workflow %s of %s (missing, rate-limited, or private without gh auth login / GITHUB_TOKEN), not waiting for CI\n' \
      "$CI_WORKFLOW" "$CI_REPO" >&2
    return 0
  fi
  if has_repo_changed "$CI_DIR"; then
    printf 'ci: WARN %s has uncommitted changes, which CI does not build\n' "$label" >&2
  fi
  if has_unpushed "$CI_DIR"; then
    emph
    printf '%s: Push so CI builds and caches it\n' "$label"
    regular
    git -C "$CI_DIR" push || return
  fi
  CI_SHA=$(git -C "$CI_DIR" rev-parse HEAD)
  ci_wait=true
}

# Wait until the CI build job of CI_SHA has pushed its outputs to the binary cache
# Returns 0 when cached or when no CI run exists for the commit, 1 if the job failed or timed out
# @param 1 CI build matrix name (nixos-hosts, home-hosts)
ci_wait_job() {
  [ "$ci_wait" = true ] || return 0
  ci_job="$CI_JOB_PREFIX($1)"
  ci_job_legacy="$CI_JOB_PREFIX$1"
  ci_start=$(date +%s)
  ci_last=""
  # Few requests: a run appears seconds after the push, then its jobs are checked once a minute after
  # CI_MIN_DURATION (every 2 minutes without authentication, limited to 60 requests/hour)
  ci_start_interval=15
  ci_interval=60
  if ! ci_api_authenticated; then ci_interval=120; fi
  emph
  printf 'ci: Wait for "%s" of %s@%.7s to reach the binary cache (Ctrl-C to abort)\n' "$ci_job" "$CI_REPO" "$CI_SHA"
  regular
  while :; do
    ci_elapsed=$(($(date +%s) - ci_start))
    ci_state=""
    if [ -z "$CI_RUN_ID" ]; then
      # Only runs that push to the cache: of pushes, or started on the update branch, preferably already successful
      ci_runs=$(ci_api "repos/$CI_REPO/actions/workflows/$CI_WORKFLOW/runs?head_sha=$CI_SHA&per_page=100" 2>/dev/null |
        jq --arg update "$UPDATE_BRANCH" '[.workflow_runs[]
          | select(.event == "push" or (.event == "workflow_dispatch" and .head_branch == $update))]
          | {workflow_runs: (map(select(.conclusion == "success")) + .)}' 2>/dev/null || true)
      CI_RUN_ID=$(printf '%s' "$ci_runs" | jq -r '.workflow_runs[0].id // empty' 2>/dev/null || true)
      if [ -n "$CI_RUN_ID" ]; then
        printf 'ci: Run %s\n' "$(printf '%s' "$ci_runs" | jq -r '.workflow_runs[0].html_url')"
        # An already completed run is checked at once, else not before it can have succeeded
        CI_RUN_READY=$(printf '%s' "$ci_runs" | jq -r --argjson min "$CI_MIN_DURATION" '.workflow_runs[0]
          | if .status == "completed" then 0
            else ((.run_started_at // .created_at) | fromdateiso8601) + $min end' 2>/dev/null || printf '0')
      elif [ "$ci_elapsed" -ge "$CI_START_TIMEOUT" ]; then
        printf 'ci: No CI run for %.7s after %ss (only CI-ignored files changed?), rebuilding without waiting\n' \
          "$CI_SHA" "$ci_elapsed" >&2
        ci_wait=false # Nor for the next job
        return 0
      else
        ci_state="waiting for the run to start"
      fi
    fi
    ci_wait_for=$((CI_RUN_READY - $(date +%s)))
    if [ -n "$CI_RUN_ID" ] && [ "$ci_wait_for" -gt 0 ]; then
      printf 'ci: "%s": CI runs take at least %sm, first check in %sm%ss\n' "$ci_job" \
        "$((CI_MIN_DURATION / 60))" "$((ci_wait_for / 60))" "$((ci_wait_for % 60))"
      sleep "$ci_wait_for"
      continue
    fi
    if [ -n "$CI_RUN_ID" ]; then
      ci_jobs=$(ci_api "repos/$CI_REPO/actions/runs/$CI_RUN_ID/jobs?per_page=100" 2>/dev/null || true)
      # "<result>|<detail>": wait, done, nopush (job succeeded without pushing), fail
      ci_info=$(printf '%s' "$ci_jobs" | jq -r --arg job "$ci_job" --arg legacy "$ci_job_legacy" --arg push "$CI_PUSH_STEP" '
        ([.jobs[] | select(.name == $job or .name == $legacy)][0]) as $j
        | if $j == null then
            ([.jobs[] | select(.conclusion != null and .conclusion != "success" and .conclusion != "skipped")][0]) as $f
            | if $f == null then "wait|waiting for the job to start"
              else "fail|did not run, \"\($f.name)\" concluded \($f.conclusion)" end
          elif $j.status != "completed" then
            ([$j.steps[]? | select(.status == "in_progress")][0].name) as $s
            | "wait|\($j.status)" + (if $s then " (\($s))" else "" end)
          elif $j.conclusion != "success" then "fail|concluded \($j.conclusion)"
          else
            ([$j.steps[]? | select(.name == $push)][0].conclusion) as $p
            | if $p == "success" then "done|pushed to the binary cache"
              else "nopush|succeeded, but its cache push step is \($p // "missing")" end
          end' 2>/dev/null || true)
      case "$ci_info" in
      done\|*)
        emph
        printf 'ci: "%s" %s\n' "$ci_job" "${ci_info#*|}"
        regular
        return 0
        ;;
      nopush\|*)
        printf 'ci: WARN "%s" %s, the rebuild may compile locally\n' "$ci_job" "${ci_info#*|}" >&2
        return 0
        ;;
      fail\|*)
        printf 'ci: "%s" %s, not rebuilding (rerun without ci to build locally)\n' "$ci_job" "${ci_info#*|}" >&2
        return 1
        ;;
      wait\|*) ci_state="${ci_info#*|}" ;;
      *) ci_state="GitHub API unreachable or rate-limited, retrying" ;;
      esac
    fi
    if [ "$ci_elapsed" -ge "$CI_TIMEOUT" ]; then
      printf 'ci: "%s" not cached after %sm, not rebuilding (CFG_CI_TIMEOUT)\n' "$ci_job" "$((ci_elapsed / 60))" >&2
      return 1
    fi
    if [ "$ci_state" != "$ci_last" ]; then
      printf 'ci: "%s": %s (%sm elapsed)\n' "$ci_job" "$ci_state" "$((ci_elapsed / 60))"
      ci_last="$ci_state"
    fi
    if [ -n "$CI_RUN_ID" ]; then
      sleep "$ci_interval"
    else
      sleep "$ci_start_interval"
    fi
  done
}

rebase_unpushed() {
  repo="$1"
  if ! git -C "$repo" rev-parse --verify '@{upstream}' >/dev/null 2>&1; then
    return 0
  fi
  ahead=$(git -C "$repo" rev-list --count '@{upstream}..HEAD' 2>/dev/null || printf '0')
  if [ "$ahead" -gt 0 ]; then
    git -C "$repo" rebase -i '@{upstream}' || return
  fi
}

rebase_all() {
  msg=""
  if [ "$has_subflake" = true ]; then
    emph
    printf '%s: Rebase unpushed commits\n' "$SUBFLAKE_INPUT"
    regular
    rebase_unpushed "$SUBFLAKE_DIR" || return
    msg=$(git -C "$SUBFLAKE_DIR" log -1 --pretty=format:%s HEAD --not --remotes 2>/dev/null || true)
    git -C "$SUBFLAKE_DIR" push || return
  fi
  emph
  printf 'top-level: Rebase unpushed commits\n'
  regular
  if [ "$is_submodule" = true ] && [ -n "$msg" ] &&
    has_unpushed "$TOPLEVEL_DIR"; then
    git -C "$TOPLEVEL_DIR" add "$SUBFLAKE_DIR"
    # Mirror last submodule’s Git commit message on top-level’s last commit
    git -C "$TOPLEVEL_DIR" commit --amend --message "$msg"
  fi
  rebase_unpushed "$TOPLEVEL_DIR"
}

# Tag HEAD of the released (public) repo with the next SemVer tag via the release script
release_repo() {
  if [ "$has_subflake" = true ]; then
    rel_dir="$SUBFLAKE_DIR"
  else
    rel_dir="$TOPLEVEL_DIR"
  fi
  label=$(repo_label "$rel_dir")
  emph
  printf '%s: Create SemVer release tag\n' "$label"
  regular
  if [ -n "${RELEASE_CMD:-}" ]; then
    "$RELEASE_CMD" -C "$rel_dir"
  elif command -v release >/dev/null 2>&1; then
    release -C "$rel_dir"
  else
    "$(dirname "$0")/release.sh" -C "$rel_dir"
  fi
}

detect_layout
if [ "$has_subflake" = false ]; then
  emph
  printf 'Single flake repo mode (%s)\n' "$TOPLEVEL_DIR"
  regular
fi

update_inputs=false     # Whether to update flake inputs
rebuild_system=false    # Has the user explicitly asked to rebuild the system
rebuild_home=false      # Has the user explicitly asked to rebuild the home
push_repositories=false # Whether to push the Git repositories after update
create_release=false    # Whether to create a SemVer release tag on the released repo
local_mode=false        # Override local public repo without pushing
offline_mode=false      # Full offline rebuild (--offline, auto-enabled when fetch fails)
ci_mode=false           # Wait for CI to push builds to the binary cache before rebuilding
ci_wait=false           # Whether CI is actually waited for (see ci_prepare)
power_state=''          # Whether to suspend, turn off or reboot the computer
while [ "$#" -gt 0 ]; do
  case "$1" in
  h | help | -h | --help)
    show_help
    exit
    ;;
  c | d | cd)
    emph
    printf 'You can exit the shell to get back to previous working directory\n'
    regular
    cd "$EDIT_DIR" || exit
    if [ -n "${2:-}" ] && [ -d "$2" ]; then
      cd "$2" || exit
    fi
    if command -v nu >/dev/null 2>&1; then
      exec nu
    else
      exec "${SHELL:-/bin/sh}"
    fi
    ;;
  l | log | logs | stat | stats | status)
    public_logs_status
    exit
    ;;
  u | up | update | upgrade)
    update_inputs=true
    ;;
  s | sy | sys | system | os)
    rebuild_system=true
    ;;
  r | re | rebuild | home)
    rebuild_home=true
    ;;
  p | pu | push)
    push_repositories=true
    ;;
  release | iso)
    create_release=true
    ;;
  loc | local)
    local_mode=true
    ;;
  offl | offline)
    local_mode=true
    offline_mode=true
    ;;
  ci)
    ci_mode=true
    ;;
  sus | sleep | suspend)
    power_state="suspend"
    ;;
  off | poweroff | shutdown)
    power_state="poweroff"
    ;;
  boot | reboot | restart)
    power_state="reboot"
    ;;
  *)
    commit_msg=$(printf '%s' "$*" | sed 's/^[[:space:]]*//; s/[[:space:]]*$//')
    break
    ;;
  esac
  shift
done

commit_type="${commit_msg%%[(:]*}"
will_edit=false
if [ -n "$commit_msg" ] || {
  [ "$update_inputs" = false ] && [ "$push_repositories" = false ] &&
    [ "$rebuild_system" = false ] && [ "$rebuild_home" = false ] &&
    [ "$create_release" = false ]
}; then
  will_edit=true
fi

strong
printf 'Layout: %s (top-level: %s%s)\n' \
  "$(if [ "$has_subflake" = true ]; then if [ "$is_submodule" = true ]; then printf 'submodule'; else printf 'sibling'; fi; else printf 'standalone'; fi)" \
  "$TOPLEVEL_DIR" \
  "$(if [ "$has_subflake" = true ]; then printf ', %s: %s' "$SUBFLAKE_INPUT" "$SUBFLAKE_DIR"; fi)"
printf 'Update Nix Flake inputs: %s\n' "$update_inputs"
printf 'Rebuild NixOS system: %s\n' "$rebuild_system"
printf 'Rebuild Home Manager home: %s\n' "$rebuild_home"
printf 'Commit message: "%s"\n' "$commit_msg"
printf 'Commit type: "%s"\n' "$commit_type"
printf 'Create SemVer release tag: %s\n' "$create_release"
printf 'Push Git repositories: %s\n' "$push_repositories"
printf 'Local mode: %s (offline: %s)\n' "$local_mode" "$offline_mode"
printf 'Wait for CI binary cache: %s\n' "$ci_mode"
printf 'Power state change: "%s"\n' "$power_state"
regular

# If not editing interactively, ask sudo upfront so all subsequent steps run unattended
if [ "$rebuild_system" = true ] && [ "$will_edit" = false ]; then
  _sudo_keepalive_start
fi

_inhibit_start

# Fetch synchronously before mutating git to avoid index.lock races and garbled output
if [ "$local_mode" = false ] && [ "$offline_mode" = false ]; then
  fetch_repos || true
fi
if [ "$update_inputs" = true ]; then
  update_subflake_inputs || exit
fi
# Always edit and commit if commit message is not empty
if [ "$will_edit" = true ]; then
  edit
  # Ask sudo immediately after closing the editor so commit + rebuilds run unattended
  if [ "$rebuild_system" = true ]; then
    _sudo_keepalive_start
  fi
fi
if [ -n "$commit_msg" ]; then
  commit_all "$commit_msg"
elif [ "$will_edit" = true ]; then
  amend_all
fi
if [ "$rebuild_system" = true ] || [ "$rebuild_home" = true ]; then
  ci_prepare || exit
fi
if [ "$rebuild_system" = true ]; then
  ci_wait_job nixos-hosts || exit
  rebuild_system_cmd || exit
fi
if [ "$rebuild_home" = true ]; then
  ci_wait_job home-hosts || exit
  rebuild_home_cmd || exit
fi
if [ "$rebuild_system" = true ] || [ "$rebuild_home" = true ]; then
  gc_after_rebuild
fi
if [ "$create_release" = true ]; then
  release_repo || exit
fi
if [ "$push_repositories" = true ]; then
  if [ "$local_mode" = true ] || [ "$offline_mode" = true ]; then
    emph
    printf 'Local/offline mode: skipping git push\n'
    regular
  else
    # Rebase interactively before pushing, if not doing any other operations
    if [ "$rebuild_system" = false ] && [ "$rebuild_home" = false ] &&
      [ "$update_inputs" = false ] && [ "$create_release" = false ] &&
      [ -z "$commit_msg" ] && [ -z "$power_state" ]; then
      rebase_all
    fi
    if [ "$has_subflake" = true ]; then
      emph
      printf '%s: Push subflake repository\n' "$SUBFLAKE_INPUT"
      regular
      git -C "$SUBFLAKE_DIR" push --follow-tags || exit
      # Sync top-level flake.lock with the newly pushed subflake revision if needed
      update_toplevel_inputs "$SUBFLAKE_INPUT" || exit
      if [ "$is_submodule" = true ]; then
        if has_repo_changed "$TOPLEVEL_DIR" "$SUBFLAKE_DIR" flake.lock; then
          git -C "$TOPLEVEL_DIR" add "$SUBFLAKE_DIR" flake.lock
          if has_unpushed "$TOPLEVEL_DIR"; then
            git -C "$TOPLEVEL_DIR" commit --amend --no-edit
          else
            git -C "$TOPLEVEL_DIR" commit --message "flake.lock: update $SUBFLAKE_INPUT"
          fi
        fi
      elif has_repo_changed "$TOPLEVEL_DIR" flake.lock; then
        git -C "$TOPLEVEL_DIR" add flake.lock
        if has_unpushed "$TOPLEVEL_DIR"; then
          git -C "$TOPLEVEL_DIR" commit --amend --no-edit
        else
          git -C "$TOPLEVEL_DIR" commit --message "flake.lock: update $SUBFLAKE_INPUT"
        fi
      fi
    fi
    emph
    printf 'top-level: Push flake repository\n'
    regular
    git -C "$TOPLEVEL_DIR" push --follow-tags
  fi
fi
if [ -n "$power_state" ]; then
  # Release inhibitor cleanly before invoking systemctl (no sleep race)
  _inhibit_stop
  exec systemctl "$power_state"
fi
