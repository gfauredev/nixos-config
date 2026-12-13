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
  echo
  echo "- re[build]:  Rebuild home config with nh home without opening the editor."
  echo "- s[ystem]:   Rebuild the NixOS system with nh os (asks sudo)."
  echo "- u[pdate]:   Update every flake inputs (don’t edit the configuration)."
  echo "- loc[al]:    Evaluate local public repo via --override-input without pushing."
  echo "- offl[ine]:  Full offline rebuild (--offline + --override-input + no fetch/push)."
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

# Fetch a Git repository’s origin with a bounded timeout (works behind ICMP-blocking firewalls)
fetch_one_repo() {
  repo="$1"
  label=$(repo_label "$repo")
  emph
  printf '%s: Fetch latest changes (timeout 10s, recurses into submodules)\n' "$label"
  regular
  timeout 10 env GIT_SSH_COMMAND="ssh -o ConnectTimeout=5 -o BatchMode=yes" \
    git -C "$repo" fetch --all --recurse-submodules=yes
}

# Fetch top-level and (in sibling mode) public repository; auto-enable offline mode if unreachable
fetch_repos() {
  fetch_failed=false
  if ! fetch_one_repo "$TOPLEVEL_DIR"; then
    fetch_failed=true
  fi
  if [ "$has_subflake" = true ] && [ "$is_submodule" = false ]; then
    if ! fetch_one_repo "$SUBFLAKE_DIR"; then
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

ensure_default_branch() {
  repo="$1"
  label=$(repo_label "$repo")
  printf '%s: Check which branch we use to build\n' "$label"
  current_branch=$(git -C "$repo" symbolic-ref --short HEAD 2>/dev/null || true)
  if [ -z "$current_branch" ]; then
    echo "Result: Detached HEAD state (not on any branch)."
    return 1
  fi
  # Read server’s default branch
  default_branch=$(git -C "$repo" symbolic-ref refs/remotes/origin/HEAD 2>/dev/null || true)
  # If origin/HEAD is missing locally, try querying origin with a short timeout (don't fail offline)
  if [ -z "$default_branch" ] && [ "$offline_mode" = false ]; then
    echo "Querying 'origin', local cache missing default branch ref" >&2
    timeout 5 env GIT_SSH_COMMAND="ssh -o ConnectTimeout=3 -o BatchMode=yes" \
      git -C "$repo" remote set-head origin --auto >/dev/null 2>&1 || true
    default_branch=$(git -C "$repo" symbolic-ref refs/remotes/origin/HEAD 2>/dev/null || true)
  fi
  if [ -z "$default_branch" ]; then
    echo "WARN: Cannot determine remote default branch (offline or no 'origin' remote), continuing on $current_branch" >&2
    return 0
  fi
  # Strip 'refs/remotes/origin/' to get just the branch name
  default_branch=${default_branch#refs/remotes/origin/}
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
    [ -n "$(git -C "$SUBFLAKE_DIR" log --not --remotes -1 HEAD 2>/dev/null || true)" ]; then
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

# Update public config and top-level flake inputs (never pushes before rebuild succeeds)
update_subflake_inputs() {
  if [ "$offline_mode" = true ]; then
    printf 'cfg: cannot update flake inputs in offline mode\n' >&2
    return 1
  fi
  if [ "$has_subflake" = true ]; then
    emph
    printf '%s: Update flake inputs\n' "$SUBFLAKE_INPUT"
    regular
    nix flake update --flake "$SUBFLAKE_DIR" --commit-lock-file || return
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
  if [ -n "$(git -C "$repo" log --not --remotes -1 HEAD 2>/dev/null || true)" ]; then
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
    msg=$(git -C "$SUBFLAKE_DIR" log --not --remotes -1 --pretty=format:%s HEAD 2>/dev/null || true)
    git -C "$SUBFLAKE_DIR" push || return
  fi
  emph
  printf 'top-level: Rebase unpushed commits\n'
  regular
  if [ "$is_submodule" = true ] && [ -n "$msg" ] &&
    [ -n "$(git -C "$TOPLEVEL_DIR" log --not --remotes -1 HEAD 2>/dev/null || true)" ]; then
    git -C "$TOPLEVEL_DIR" add "$SUBFLAKE_DIR"
    # Mirror last submodule’s Git commit message on top-level’s last commit
    git -C "$TOPLEVEL_DIR" commit --amend --message "$msg"
  fi
  rebase_unpushed "$TOPLEVEL_DIR"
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
local_mode=false        # Override local public repo without pushing
offline_mode=false      # Full offline rebuild (--offline, auto-enabled when fetch fails)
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
  r | re | rebuild)
    rebuild_home=true
    ;;
  p | pu | push)
    push_repositories=true
    ;;
  loc | local)
    local_mode=true
    ;;
  offl | offline)
    local_mode=true
    offline_mode=true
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
    [ "$rebuild_system" = false ] && [ "$rebuild_home" = false ]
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
printf 'Push Git repositories: %s\n' "$push_repositories"
printf 'Local mode: %s (offline: %s)\n' "$local_mode" "$offline_mode"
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
if [ "$rebuild_system" = true ]; then
  rebuild_system_cmd || exit
fi
if [ "$rebuild_home" = true ]; then
  rebuild_home_cmd || exit
fi
if [ "$rebuild_system" = true ] || [ "$rebuild_home" = true ]; then
  gc_after_rebuild
fi
if [ "$push_repositories" = true ]; then
  if [ "$local_mode" = true ] || [ "$offline_mode" = true ]; then
    emph
    printf 'Local/offline mode: skipping git push\n'
    regular
  else
    # Rebase interactively before pushing, if not doing any other operations
    if [ "$rebuild_system" = false ] && [ "$rebuild_home" = false ] &&
      [ "$update_inputs" = false ] &&
      [ -z "$commit_msg" ] && [ -z "$power_state" ]; then
      rebase_all
    fi
    if [ "$has_subflake" = true ]; then
      emph
      printf '%s: Push subflake repository\n' "$SUBFLAKE_INPUT"
      regular
      git -C "$SUBFLAKE_DIR" push || exit
      # Sync top-level flake.lock with the newly pushed subflake revision if needed
      update_toplevel_inputs "$SUBFLAKE_INPUT" || exit
      if [ "$is_submodule" = true ]; then
        if has_repo_changed "$TOPLEVEL_DIR" "$SUBFLAKE_DIR" flake.lock; then
          git -C "$TOPLEVEL_DIR" add "$SUBFLAKE_DIR" flake.lock
          if [ -n "$(git -C "$TOPLEVEL_DIR" log --not --remotes -1 HEAD 2>/dev/null || true)" ]; then
            git -C "$TOPLEVEL_DIR" commit --amend --no-edit
          else
            git -C "$TOPLEVEL_DIR" commit --message "flake.lock: update $SUBFLAKE_INPUT"
          fi
        fi
      elif has_repo_changed "$TOPLEVEL_DIR" flake.lock; then
        git -C "$TOPLEVEL_DIR" add flake.lock
        if [ -n "$(git -C "$TOPLEVEL_DIR" log --not --remotes -1 HEAD 2>/dev/null || true)" ]; then
          git -C "$TOPLEVEL_DIR" commit --amend --no-edit
        else
          git -C "$TOPLEVEL_DIR" commit --message "flake.lock: update $SUBFLAKE_INPUT"
        fi
      fi
    fi
    emph
    printf 'top-level: Push flake repository\n'
    regular
    git -C "$TOPLEVEL_DIR" push
  fi
fi
if [ -n "$power_state" ]; then
  # Release inhibitor cleanly before invoking systemctl (no sleep race)
  _inhibit_stop
  exec systemctl "$power_state"
fi
