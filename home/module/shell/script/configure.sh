#!/bin/sh
set -eu
# This script allows to easily manage Nix flake system & home configs.
# It supports having a sub flake (eg. public) used as input by the top-level.
# TODO make this script able to install NixOS from live ISO if autodected in
#   this situation; clone the latest config (+ needed Git token)
#   into the writeable /mnt/config and falls back to copying the
#   readonly /etc/config-flake into /mnt/config after a 3s timeout

# Global CONSTANTS
SUBFLAKE='public' # Sub flake (usually public config) location
# Global variables
commit_msg=''  # Message to be constructed with remaining arguments
commit_type='' # Type of commit, new feature, bugfix…
has_subflake=false
INHIBIT_PID=""
SUDO_KEEPALIVE_PID=""
STTY_SAVE=""

_inhibit_start() {
  if command -v systemd-inhibit >/dev/null 2>&1; then
    systemd-inhibit --what="shutdown:sleep" --who="cfg" --why="Configuring" --mode="block" \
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
  echo "- c[d]:       Open the default shell ($SHELL) in the flake config dir."
  echo "- l[og]:      Display Git logs and status of the configuration’s repo."
  echo "- p[ush]:     Push the Git repositories after successful rebuild."
  echo
  echo "- re[build]:  Rebuild home config without opening the editor."
  echo "- s[ystem]:   Rebuild the NixOS system with nixos-rebuild (asks sudo)."
  echo "- u[pdate]:   Update every flake inputs (don’t edit the configuration)."
  echo "- loc[al]:    Evaluate local ./public tree without pushing (auto-enabled offline)."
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

# Show configuration Git logs and status
public_logs_status() {
  target='.'
  if [ "$has_subflake" = true ]; then
    target="$SUBFLAKE"
  fi
  git -C "$target" log --oneline || exit
  git -C "$target" status || exit
}

# Fetch the current Git repository’s origin, recursing into submodules (bounded timeout, works behind ICMP-blocking firewalls)
fetch_recurse() {
  emph
  printf 'top-level: Fetch latest changes (timeout 10s, recurses into submodules)\n'
  regular
  if timeout 10 env GIT_SSH_COMMAND="ssh -o ConnectTimeout=5 -o BatchMode=yes" \
    git fetch --all --recurse-submodules=yes; then
    :
  else
    emph
    printf 'Remote not reachable or fetch timed out, enabling local mode (--override-input)\n'
    regular
    local_mode=true
  fi
}

ensure_default_branch() {
  printf '%s: Check which branch we use to build\n' "$1"
  current_branch=$(git -C "$1" symbolic-ref --short HEAD 2>/dev/null || true)
  if [ -z "$current_branch" ]; then
    echo "Result: Detached HEAD state (not on any branch)."
    return 1
  fi
  # Read server’s default branch
  default_branch=$(git -C "$1" symbolic-ref refs/remotes/origin/HEAD 2>/dev/null || true)
  # If origin/HEAD is missing locally, try querying origin with a short timeout (don't fail offline)
  if [ -z "$default_branch" ]; then
    echo "Querying 'origin', local cache missing default branch ref" >&2
    timeout 5 env GIT_SSH_COMMAND="ssh -o ConnectTimeout=3 -o BatchMode=yes" \
      git -C "$1" remote set-head origin --auto >/dev/null 2>&1 || true
    default_branch=$(git -C "$1" symbolic-ref refs/remotes/origin/HEAD 2>/dev/null || true)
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

# Return 0 if the local subflake directory must override flake.lock (offline, dirty, or unpushed commits)
subflake_needs_override() {
  [ "$has_subflake" = true ] || return 1
  if [ "$local_mode" = true ] ||
    has_repo_changed "$SUBFLAKE" ||
    [ -n "$(git -C "$SUBFLAKE" log --not --remotes -1 HEAD 2>/dev/null || true)" ]; then
    return 0
  fi
  return 1
}

# Update public config and top-level flake inputs (never pushes before rebuild succeeds)
update_subflake_inputs() {
  if [ "$has_subflake" = true ]; then
    emph
    printf '%s: Update flake inputs\n' "$SUBFLAKE"
    regular
    nix flake update --flake "./$SUBFLAKE" --commit-lock-file || return
    update_toplevel_inputs || return
    if has_repo_changed . "$SUBFLAKE" flake.lock; then
      emph
      printf 'top-level: Commit updated %s submodule and flake.lock\n' "$SUBFLAKE"
      regular
      git add "$SUBFLAKE" flake.lock
      git commit --message "flake.lock: update inputs"
    fi
  else
    update_toplevel_inputs || return
    if has_repo_changed . flake.lock; then
      git add flake.lock
      git commit --message "flake.lock: update inputs"
    fi
  fi
}

# Update top-level config flake inputs (pass optional input name(s) to restrict update)
update_toplevel_inputs() {
  emph
  printf 'top-level: Update %s flake inputs%s\n' "$(pwd)" "${*:+ ($*)}"
  regular
  nix flake update "$@"
}

# Return 0 if there are uncommitted changes, 1 otherwise
# @param 1 (sub)directory containing Git repository to test
# @param * eventual (sub)directories to which restrict the test for changes
has_repo_changed() {
  repo_path="$1"
  shift
  [ -n "$(git -C "$repo_path" status --porcelain -- "$@")" ]
}

# @param 1 (sub)directory containing Git repository to commit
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
    # Acknowledged: runs gitleaks with default rules (no explicit --config .gitleaks.toml)
    # and leaves files staged if gitleaks fails
    (cd "$repo_path" && gitleaks git --staged --no-banner) || return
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
    ensure_default_branch "$SUBFLAKE"
    regular
    emph
    printf '%s: Commit flake repository\n' "$SUBFLAKE"
    regular
    if has_repo_changed "$SUBFLAKE"; then
      commit_all_changes "$SUBFLAKE" --message "$1" || return
    fi
  else
    emph
    ensure_default_branch .
    regular
  fi
  if has_repo_changed .; then
    emph
    printf 'top-level: Commit flake repository (including eventual inputs update)\n'
    regular
    commit_all_changes . --message "$1"
  fi
}

# Add changes made in a Git repo to the last commit, but
# - Fails (return 1) if there are no changes to be added to the last commit
# - Creates a new commit if commits are already pushed, to prevent conflicts
# @param 1 (sub)directory containing Git repo to amend
protected_amend() {
  DIR="$1"
  if [ "$1" = "." ]; then
    DIR="top-level"
  fi
  if ! has_repo_changed "$1"; then
    emph
    printf '%s: No uncommitted changes, not amending\n' "$DIR"
    regular
    return 1
  fi
  if [ -n "$(git -C "$1" log --not --remotes -1 HEAD 2>/dev/null || true)" ]; then
    emph
    printf '%s: Last commit is not pushed, amending\n' "$DIR"
    regular
    commit_all_changes "$1" --amend || return
  else
    emph
    printf '%s: All commits pushed, no one to amend, create new commit instead\n' "$DIR"
    regular
    commit_all_changes "$1" || return
  fi
}

# @param 1 sub-directory containing Git repository to commit
extract_last_commit_msg() {
  commit_msg=$(git -C "$1" log -1 --pretty=format:%s)
  commit_type="${commit_msg%%[(:]*}"
  strong
  printf '\tCommit type (edited interactively): "%s"\n' "$commit_type"
  regular
}

edit() {
  emph
  printf 'Start default text editor\n'
  regular
  "${EDITOR:-hx}" .
}

amend_all() {
  if [ "$has_subflake" = true ] && protected_amend "$SUBFLAKE"; then
    extract_last_commit_msg "$SUBFLAKE"
  fi
  # Acknowledged: `|| true` treats "no changes" (exit 1) and commit/gitleaks failures identically
  protected_amend . || true
}

rebuild_system_cmd() {
  if [ "$power_state" = "poweroff" ] || [ "$power_state" = "reboot" ]; then
    action="boot" # Will reboot anyway
  else
    action="switch"
  fi
  set -- --flake .
  if subflake_needs_override; then
    set -- "$@" --override-input "$SUBFLAKE" "path:./$SUBFLAKE"
  fi
  emph
  printf 'NixOS system rebuild: "sudo nixos-rebuild %s %s"\n' "$*" "$action"
  regular
  if ! sudo nixos-rebuild "$@" "$action"; then
    emph
    printf 'Failed update, exiting\n'
    regular
    return 1
  fi
  _sudo_keepalive_stop
}

rebuild_home_cmd() {
  backup_ext="hm-backup-$(date +%Y%m%d%H%M%S)"
  set -- --flake .
  if subflake_needs_override; then
    set -- "$@" --override-input "$SUBFLAKE" "path:./$SUBFLAKE"
  fi
  emph
  printf 'Home Manager home rebuild: "home-manager %s switch -b %s"\n' "$*" "$backup_ext"
  regular
  home-manager "$@" switch -b "$backup_ext" || return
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
    printf '%s: Rebase unpushed commits\n' "$SUBFLAKE"
    regular
    rebase_unpushed "$SUBFLAKE" || return
    msg=$(git -C "$SUBFLAKE" log --not --remotes -1 --pretty=format:%s HEAD 2>/dev/null || true)
    git -C "$SUBFLAKE" push || return
  fi
  emph
  printf 'top-level: Rebase unpushed commits\n'
  regular
  if [ -n "$msg" ] &&
    [ -n "$(git log --not --remotes -1 HEAD 2>/dev/null || true)" ]; then
    if [ "$has_subflake" = true ]; then
      git add "$SUBFLAKE"
    fi
    # Mirror last submodule’s Git commit message on top-level’s last commit
    git commit --amend --message "$msg"
  fi
  rebase_unpushed .
}

if [ -d "$SUBFLAKE" ] && [ -e "$SUBFLAKE/.git" ]; then
  has_subflake=true
else
  emph
  printf 'No %s Git submodule found in %s (standalone mode)\n' "$SUBFLAKE" "$(pwd)"
  regular
fi

update_inputs=false     # Whether to update flake inputs
rebuild_system=false    # Has the user explicitly asked to rebuild the system
rebuild_home=false      # Has the user explicitly asked to rebuild the home
push_repositories=false # Whether to push the Git repositories after update
local_mode=false        # Override ./public locally without pushing (auto-enabled offline)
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
  loc | local | offline)
    local_mode=true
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
printf 'Update Nix Flake inputs: %s\n' "$update_inputs"
printf 'Rebuild NixOS system: %s\n' "$rebuild_system"
printf 'Rebuild Home Manager home: %s\n' "$rebuild_home"
printf 'Commit message: "%s"\n' "$commit_msg"
printf 'Commit type: "%s"\n' "$commit_type"
printf 'Push Git repositories: %s\n' "$push_repositories"
printf 'Local/offline mode: %s\n' "$local_mode"
printf 'Power state change: "%s"\n' "$power_state"
regular

# If not editing interactively, ask sudo upfront so all subsequent steps run unattended
if [ "$rebuild_system" = true ] && [ "$will_edit" = false ]; then
  _sudo_keepalive_start
fi

_inhibit_start

# Fetch synchronously before mutating git to avoid index.lock races and garbled output
if [ "$local_mode" = false ]; then
  fetch_recurse || true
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
if [ "$push_repositories" = true ]; then
  if [ "$local_mode" = true ]; then
    emph
    printf 'Local mode: skipping git push\n'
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
      printf '%s: Push subflake repository\n' "$SUBFLAKE"
      regular
      git -C "$SUBFLAKE" push || exit
      # Sync top-level flake.lock with the newly pushed subflake revision if needed
      update_toplevel_inputs "$SUBFLAKE" || exit
      if has_repo_changed . "$SUBFLAKE" flake.lock; then
        git add "$SUBFLAKE" flake.lock
        if [ -n "$(git log --not --remotes -1 HEAD 2>/dev/null || true)" ]; then
          git commit --amend --no-edit
        else
          git commit --message "flake.lock: update $SUBFLAKE"
        fi
      fi
    fi
    emph
    printf 'top-level: Push flake repository\n'
    regular
    git push
  fi
fi
if [ -n "$power_state" ]; then
  # Release inhibitor cleanly before invoking systemctl (no sleep race)
  _inhibit_stop
  exec systemctl "$power_state"
fi
