#!/bin/sh

set -eu
IMPORTANT="$HOME/author $HOME/collect"
ARCHIVE="$HOME/shelve"
CONFIG="${XDG_CONFIG_HOME:-$HOME/.config}"
EXCLUDE_COMMON="$CONFIG/backup/exclude-common.glob"
EXCLUDE_IMG="$CONFIG/backup/exclude-img.glob"
LAST_RESTIC_REPO=""
ARCHIVE_BACKED_UP="" # Only offer to clean ARCHIVE once it has been saved
BG_PIDS=""           # Background jobs (cloud syncs) to wait for
BG_LOGS=""           # Temp log files for background cloud syncs
DU_EXCLUDE=""        # Temp du-compatible exclude file (GNU du lacks ** globs)
FAILED=0
STTY_SAVE=""
INHIBIT_PID=""

_usage() {
  cat <<EOF
Usage: $(basename "$0") <destination> [cloud_destinations...]

  *drive* <remote>...        rclone sync IMPORTANT, copy ARCHIVE to each remote
  *back* <repo> [remote]...  restic backup IMPORTANT + ARCHIVE to <repo>,
                             then restic copy to each remote via restic's rclone backend
  <path>                     rsync IMPORTANT to <path>
EOF
}

_cleanup() {
  if [ -n "$STTY_SAVE" ]; then stty "$STTY_SAVE" 2>/dev/null || true; fi
  for entry in $BG_PIDS; do
    pid=${entry%%:*}
    kill -TERM -- "-$pid" 2>/dev/null || kill -TERM "$pid" 2>/dev/null || true
  done
  for entry in $BG_PIDS; do
    pid=${entry%%:*}
    wait "$pid" 2>/dev/null || true
  done
  if [ -n "$INHIBIT_PID" ]; then kill "$INHIBIT_PID" 2>/dev/null || true; fi
  if [ -n "$DU_EXCLUDE" ]; then rm -f "$DU_EXCLUDE" 2>/dev/null || true; fi
  for log in $BG_LOGS; do
    rm -f "$log" 2>/dev/null || true
  done
  return 0
}

# Hold one inhibitor lock for the whole script lifetime
# tail --pid makes it release itself even if this script gets SIGKILLed
_inhibit_start() {
  if command -v systemd-inhibit >/dev/null 2>&1; then
    systemd-inhibit --what="shutdown:sleep:handle-lid-switch" --who="backup.sh" \
      --why="Backup started at $(date +%R) in progress" \
      tail --pid=$$ -f /dev/null &
    INHIBIT_PID=$!
  fi
}

_rsync() {
  rsync --verbose --archive --human-readable --partial --progress \
    --exclude-from="$EXCLUDE_COMMON" --exclude-from="$EXCLUDE_IMG" "$@"
}

# Acknowledged: RESTIC_PASSWORD / RESTIC_FROM_PASSWORD are passed via process env
# (inherited by child `rclone serve restic` processes spawned by restic's rclone backend)
# rather than via a temporary --password-file
_restic_env() {
  if [ -n "${_RESTIC_PW:-}" ]; then
    RESTIC_PASSWORD="$_RESTIC_PW" RESTIC_FROM_PASSWORD="$_RESTIC_PW" "$@"
  elif [ -z "${RESTIC_FROM_PASSWORD:-}${RESTIC_FROM_PASSWORD_FILE:-}${RESTIC_FROM_PASSWORD_COMMAND:-}" ]; then
    if [ -n "${RESTIC_PASSWORD:-}" ]; then
      RESTIC_FROM_PASSWORD="$RESTIC_PASSWORD" "$@"
    elif [ -n "${RESTIC_PASSWORD_FILE:-}" ]; then
      RESTIC_FROM_PASSWORD_FILE="$RESTIC_PASSWORD_FILE" "$@"
    elif [ -n "${RESTIC_PASSWORD_COMMAND:-}" ]; then
      RESTIC_FROM_PASSWORD_COMMAND="$RESTIC_PASSWORD_COMMAND" "$@"
    else
      "$@"
    fi
  else
    "$@"
  fi
}

_restic_run() {
  _restic_env restic "$@"
}

_restic() {
  repo="$1"
  shift
  LAST_RESTIC_REPO="$repo"
  _restic_run --repo "$repo" --verbose --pack-size=128 backup --exclude-caches \
    --exclude-file="$EXCLUDE_COMMON" "$@"
}

# Return remote-specific rclone tuning flags (Proton rate limits, Google Drive chunk size)
_rclone_remote_flags() {
  case "$1" in
  *proton* | *pdrive*)
    printf '%s' "--transfers 1 --checkers 1 --tpslimit 1 --retries 20 --low-level-retries 10 --protondrive-replace-existing-draft"
    ;;
  *gdrive* | *google*)
    printf '%s' "--fast-list --drive-chunk-size 128M"
    ;;
  *)
    printf '%s' "--fast-list"
    ;;
  esac
}

# Copy local restic snapshots to a cloud remote via restic's native rclone backend
_restic_copy_remote() {
  local_repo="$1"
  drive_dest="$2"
  remote_repo="rclone:$(_remote "$drive_dest" "$USER-restic")"
  rclone_args="serve restic --stdio $(_rclone_remote_flags "$drive_dest")"

  cat_rc=0
  _restic_run --repo "$remote_repo" --option "rclone.args=$rclone_args" cat config >/dev/null 2>&1 || cat_rc=$?
  if [ "$cat_rc" -eq 10 ]; then
    printf "Initializing remote restic repo at %s\n" "$remote_repo"
    _restic_run --repo "$remote_repo" --option "rclone.args=$rclone_args" \
      init --from-repo "$local_repo" --copy-chunker-params
  elif [ "$cat_rc" -ne 0 ]; then
    printf "Error checking remote restic repo %s (exit %s); aborting copy\n" "$remote_repo" "$cat_rc" >&2
    return "$cat_rc"
  fi
  _restic_run --repo "$remote_repo" --option "rclone.args=$rclone_args" \
    --verbose copy --from-repo "$local_repo"
}

# Ask restic password once, reuse only for restic calls (never export to rclone/inhibit)
_restic_password() {
  [ -n "${RESTIC_PASSWORD:-}${RESTIC_PASSWORD_FILE:-}${RESTIC_PASSWORD_COMMAND:-}" ] && return 0
  [ -t 0 ] || return 0 # Let restic handle it
  printf "Restic password for %s: " "$1"
  stty -echo
  IFS= read -r _RESTIC_PW
  stty echo
  echo
}

_prompt() {
  [ -t 0 ] || return 1 # Non-interactive: default to No
  printf "\n%s (y/N, 25s timeout): " "$1"
  stty -icanon min 0 time 250
  res=$(dd bs=1 count=1 2>/dev/null || true)
  if [ "$res" = "$(printf '\033')" ]; then
    stty -icanon min 0 time 1
    dd bs=16 count=1 >/dev/null 2>&1 || true
  fi
  stty "$STTY_SAVE"
  echo
  case "$res" in [yY]*) return 0 ;; *) return 1 ;; esac
}

# Accept both "remote" and "remote:" forms
_remote() {
  case "$1" in
  *:) printf "%s%s" "$1" "$2" ;;
  *) printf "%s:%s" "$1" "$2" ;;
  esac
}

# Nearest existing ancestor, so df works before the destination exists
_existing() {
  p="$1"
  while [ ! -e "$p" ]; do p=$(dirname "$p"); done
  printf "%s" "$p"
}

_bg_restic_copy() {
  log=$(mktemp "${TMPDIR:-/tmp}/backup-bg-XXXXXX.log")
  BG_LOGS="$BG_LOGS $log"
  if command -v setsid >/dev/null 2>&1; then
    # shellcheck disable=SC2016
    _restic_env setsid sh -eu -c '
      local_repo="$1"
      remote_repo="$2"
      rclone_args="$3"
      cat_rc=0
      restic --repo "$remote_repo" --option "rclone.args=$rclone_args" cat config >/dev/null 2>&1 || cat_rc=$?
      if [ "$cat_rc" -eq 10 ]; then
        printf "Initializing remote restic repo at %s\n" "$remote_repo"
        restic --repo "$remote_repo" --option "rclone.args=$rclone_args" \
          init --from-repo "$local_repo" --copy-chunker-params
      elif [ "$cat_rc" -ne 0 ]; then
        printf "Error checking remote restic repo %s (exit %s); aborting copy\n" "$remote_repo" "$cat_rc" >&2
        exit "$cat_rc"
      fi
      exec restic --repo "$remote_repo" --option "rclone.args=$rclone_args" \
        --verbose copy --from-repo "$local_repo"
    ' _ "$1" "rclone:$(_remote "$2" "$USER-restic")" "serve restic --stdio $(_rclone_remote_flags "$2")" >"$log" 2>&1 &
  else
    _restic_copy_remote "$1" "$2" >"$log" 2>&1 &
  fi
  BG_PIDS="$BG_PIDS $!:$log"
}

_wait_bg() {
  for entry in $BG_PIDS; do
    pid=${entry%%:*}
    log=${entry#*:}
    if ! wait "$pid"; then
      FAILED=$((FAILED + 1))
      printf '\n--- Background job %s failed, log tail ---\n' "$pid" >&2
      tail -n 30 "$log" >&2 || true
    fi
  done
  BG_PIDS=""
}

case "${1:-}" in
"" | -h | --help)
  _usage
  [ -n "${1:-}" ] || exit 1
  exit 0
  ;;
esac

[ -t 0 ] && STTY_SAVE=$(stty -g)
trap _cleanup EXIT
trap 'exit 130' INT TERM HUP
_inhibit_start

case "$1" in
*drive*)
  stamp=$(date +%Y-%m-%d-%H)
  for dest in "$@"; do
    printf "Starting backup to %s\n" "$dest"
    remote_flags=$(_rclone_remote_flags "$dest")
    for dir in $IMPORTANT; do
      dirname=$(basename "$dir")
      # shellcheck disable=SC2086
      rclone sync --progress $remote_flags \
        --exclude-from="$EXCLUDE_COMMON" --exclude-from="$EXCLUDE_IMG" \
        --backup-dir "$(_remote "$dest" "$USER-trash/$stamp/$dirname")" \
        "$dir" "$(_remote "$dest" "$USER-back/$dirname")"
    done
    for dir in $ARCHIVE; do
      dirname=$(basename "$dir")
      # shellcheck disable=SC2086
      rclone copy --progress $remote_flags \
        --exclude-from="$EXCLUDE_COMMON" --exclude-from="$EXCLUDE_IMG" \
        "$dir" "$(_remote "$dest" "$USER-back/archive/$dirname")"
    done
    printf "Finished backup to %s\n" "$dest"
  done
  # Media files excluded via EXCLUDE_IMG were not uploaded, so do not mark ARCHIVE as fully backed up
  ;;
*back*)
  local_repo="$1"
  shift
  low_space=""

  # Only compare full uncompressed source size against free space on initial backup
  # (existing repos are incremental/deduplicated and would falsely trip low_space above 50% disk usage)
  if [ ! -f "$local_repo/config" ]; then
    # Build GNU du compatible patterns (strip leading **/ and trailing /**)
    DU_EXCLUDE=$(mktemp "${TMPDIR:-/tmp}/backup-du-exclude-XXXXXX")
    sed 's#^\*\*/##; s#/\*\*$##; /^$/d' "$EXCLUDE_COMMON" | sort -u >"$DU_EXCLUDE"
    # Values in KiB; restic deduplicates so this is a pessimistic estimate
    avail=$(df -k --output=avail "$(_existing "$local_repo")" | tail -n1 | tr -d ' ')
    # shellcheck disable=SC2086
    used=$({ du -skc --exclude-from="$DU_EXCLUDE" $IMPORTANT $ARCHIVE 2>/dev/null || true; } | tail -n1 | cut -f1)
    printf "Available: %s MiB, Needed (max initial): %s MiB\n" \
      "$((avail / 1024))" "$((used / 1024))"

    if [ "$avail" -le "$used" ]; then
      low_space=1
      # shellcheck disable=SC2086
      used=$({ du -skc --exclude-from="$DU_EXCLUDE" --exclude='*.large' $IMPORTANT $ARCHIVE 2>/dev/null || true; } | tail -n1 | cut -f1)
      printf "Space low on %s, excluding *.large (needed (max): %s MiB)\n" \
        "$local_repo" "$((used / 1024))"
      if [ "$avail" -le "$used" ] &&
        ! _prompt "Still possibly not enough space (dedup may save it), continue?"; then
        printf "Aborting\n"
        exit 1
      fi
    fi
  fi

  _restic_password "$local_repo"
  if [ ! -f "$local_repo/config" ]; then
    if _prompt "No restic repo at $local_repo, initialize one?"; then
      _restic_run --repo "$local_repo" init
    else
      printf "Aborting\n"
      exit 1
    fi
  fi
  printf "Backing up incrementally to %s (restic)\n" "$local_repo"
  if [ -n "$low_space" ]; then
    # shellcheck disable=SC2086
    _restic "$local_repo" --exclude='*.large' $IMPORTANT $ARCHIVE
    # *.large files in ARCHIVE were not saved, so don't offer to trash them
  else
    # shellcheck disable=SC2086
    _restic "$local_repo" $IMPORTANT $ARCHIVE
    # Acknowledged: marks ARCHIVE eligible for trash cleanup even though EXCLUDE_COMMON
    # skips .git/**, *.local, *.ignore, etc., and even on single-copy (no cloud remote) runs
    ARCHIVE_BACKED_UP=1
  fi
  for drive_dest in "$@"; do
    printf "Copying restic snapshots to %s (via restic rclone backend)\n" "$drive_dest"
    _bg_restic_copy "$local_repo" "$drive_dest"
  done
  [ -n "$BG_PIDS" ] && printf "Cloud copies backgrounded.\n"
  ;;
*)
  printf "Backing up %s to %s\n" "$IMPORTANT" "$1"
  # shellcheck disable=SC2086
  _rsync $IMPORTANT "$1/"
  ;;
esac

# Check runs while cloud copies are still going (restic check is read-only)
if [ -n "$LAST_RESTIC_REPO" ]; then
  if _prompt "Run restic check to verify integrity?"; then
    _restic_run --repo "$LAST_RESTIC_REPO" check --read-data-subset=2% ||
      FAILED=$((FAILED + 1))
  fi
fi

_wait_bg

if [ "$FAILED" -gt 0 ]; then
  printf "\n%s step(s) failed, archive cleanup disabled\n" "$FAILED" >&2
  exit 1
fi

if [ -z "$ARCHIVE_BACKED_UP" ]; then
  printf "Archive was not backed up, cleanup skipped\n"
elif _prompt "Clean archive directories?"; then
  printf "Trashing archive contents...\n"
  for dir in $ARCHIVE; do
    [ -d "$dir" ] || continue
    find "$dir/" -maxdepth 1 -mindepth 1 \
      ! -name '.stfolder' ! -name '.stignore' \
      ! -name 'stignore' ! -name 'stignore.light' \
      -exec trash --verbose {} +
  done
else
  printf "Cleanup skipped\n"
fi
