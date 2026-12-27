#!/bin/sh

set -eu
IMPORTANT="$HOME/author $HOME/collect"
ARCHIVE="$HOME/shelve"
CONFIG="${XDG_CONFIG_HOME:-$HOME/.config}"
EXCLUDE_COMMON="$CONFIG/backup/exclude-common.glob"
EXCLUDE_IMG="$CONFIG/backup/exclude-img.glob"
EXCLUDE_LARGE="$CONFIG/backup/exclude-large.glob" # *.large… (generated from sync.exclude like EXCLUDE_COMMON)

ARCHIVE_BACKED_UP="" # Only clean ARCHIVE once it has been saved
BG_PIDS=""           # Background jobs (cloud syncs) to wait for, as pid:log:destination
BG_LOGS=""           # Temp log files for background cloud syncs
DU_EXCLUDE=""        # Temp du-compatible exclude file (GNU du lacks ** globs)
BACKUP_STAMP=""      # Created as the snapshot starts: archive entries changed since are never trashed
FAILED=0
STTY_SAVE=""
INHIBIT_PID=""
HOST=$(uname -n) # Each host only ever forgets its own snapshots (restic records os.Hostname)
# Cloud copies are thinned with this policy; local repositories keep everything until space runs out
RESTIC_KEEP="${RESTIC_KEEP:---keep-daily 7 --keep-weekly 8 --keep-monthly 24 --keep-yearly 10}"
RESTIC_MARGIN_KIB="${RESTIC_MARGIN_KIB:-1048576}" # 1 GiB headroom for index/snapshot files and filesystem slack
# Report the bytes actually sent: restic counts a pack as copied once read, long before it is uploaded
RCLONE_SERVE="serve restic --stdio --stats 5s --stats-one-line --stats-log-level NOTICE"

_usage() {
  cat <<EOF
Usage: $(basename "$0") <destination> [cloud_destinations...]

  *drive* <remote>...        rclone sync IMPORTANT, copy ARCHIVE to each remote
  *back* <repo> [remote]...  restic backup IMPORTANT + ARCHIVE to <repo> (oldest snapshots
                             forgotten only when the new one would not fit), then restic copy
                             it to each remote via restic's rclone backend, thinned by RESTIC_KEEP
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
  if [ -n "$BACKUP_STAMP" ]; then rm -f "$BACKUP_STAMP" 2>/dev/null || true; fi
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

# --partial-dir: an interrupted transfer must never replace the previous good copy with a truncated one
_rsync() {
  rsync --verbose --archive --human-readable --partial-dir=.rsync-partial --progress \
    --exclude-from="$EXCLUDE_COMMON" --exclude-from="$EXCLUDE_LARGE" --exclude-from="$EXCLUDE_IMG" \
    "$@"
}

# WARN RESTIC_PASSWORD / RESTIC_FROM_PASSWORD are passed via process env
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
  rclone_args="$RCLONE_SERVE $(_rclone_remote_flags "$drive_dest")"

  cat_rc=0
  _restic_run --repo "$remote_repo" --option "rclone.args=$rclone_args" cat config >/dev/null 2>&1 || cat_rc=$?
  if [ "$cat_rc" -eq 10 ]; then
    printf "Initializing remote restic repo at %s\n" "$remote_repo"
    _restic_run --repo "$remote_repo" --option "rclone.args=$rclone_args" \
      init --quiet --from-repo "$local_repo" --copy-chunker-params
  elif [ "$cat_rc" -ne 0 ]; then
    printf "Error checking remote restic repo %s (exit %s); aborting copy\n" "$remote_repo" "$cat_rc" >&2
    return "$cat_rc"
  fi
  # Only this run's snapshot: copying all of them would re-upload those the remote's retention forgot
  _restic_run --repo "$remote_repo" --option "rclone.args=$rclone_args" \
    --verbose copy --from-repo "$local_repo" --host "$HOST" latest
  # Bounded repacking per run: repacking a cloud repository downloads and re-uploads its packs
  # shellcheck disable=SC2086
  _restic_run --repo "$remote_repo" --option "rclone.args=$rclone_args" \
    forget --host "$HOST" $RESTIC_KEEP --prune --max-repack-size 1G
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

# _prompt <question> [timeout, 25 seconds at most and by default]
_prompt() {
  [ -t 0 ] || return 1 # Non-interactive: default to No
  printf "\n%s (y/N, %ss timeout): " "$1" "${2:-25}"
  stty -icanon min 0 time "$((${2:-25} * 10))"
  res=$(dd bs=1 count=1 2>/dev/null || true)
  if [ -n "$res" ]; then # Swallow the rest of an escape sequence, or an Enter that would answer what comes next
    stty -icanon min 0 time 5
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

_avail_kib() {
  df -k --output=avail "$(_existing "$1")" | tail -n1 | tr -d ' '
}

# Pessimistic (pre-dedup, pre-compression) size of the backup sources in KiB; extra args go to du
_sources_kib() {
  if [ -z "$DU_EXCLUDE" ]; then
    # Build GNU du compatible patterns (strip leading **/ and trailing /**)
    DU_EXCLUDE=$(mktemp "${TMPDIR:-/tmp}/backup-du-exclude-XXXXXX")
    sed 's#^\*\*/##; s#/\*\*$##; /^$/d' "$EXCLUDE_COMMON" | sort -u >"$DU_EXCLUDE"
  fi
  # shellcheck disable=SC2086
  { du -skc --exclude-from="$DU_EXCLUDE" "$@" $IMPORTANT $ARCHIVE 2>/dev/null || true; } | tail -n1 | cut -f1
}

_snapshot_count() {
  { _restic_run --repo "$1" snapshots --host "$HOST" --json || true; } | tr ',' '\n' | sed -n '/"short_id"/p' | wc -l
}

# Local repositories keep every snapshot while space allows: when the next backup would not fit,
# forget this host's oldest snapshots (pruning the data only they referenced) until it does
_restic_make_room() {
  repo="$1"
  avail=$(_avail_kib "$repo")
  # Cheap upper bound first: skip the dry run (it reads every new/changed file) when even a full copy fits
  [ "$avail" -gt "$(($(_sources_kib) + RESTIC_MARGIN_KIB))" ] && return 0
  printf "Estimating the size of the next backup to %s\n" "$repo"
  # shellcheck disable=SC2086
  added=$({ _restic_run --repo "$repo" --json --pack-size=128 backup --dry-run --exclude-caches \
    --exclude-file="$EXCLUDE_COMMON" $IMPORTANT $ARCHIVE 2>/dev/null || true; } |
    sed -n '/"message_type":"summary"/s/.*"data_added_packed":\([0-9]*\).*/\1/p' | tail -n1)
  if [ -z "$added" ]; then
    printf "Could not estimate the backup size, not freeing space in %s\n" "$repo" >&2
    return 0
  fi
  need=$((added / 1024 + RESTIC_MARGIN_KIB))
  while [ "$avail" -lt "$need" ]; do
    count=$(_snapshot_count "$repo")
    if [ "$count" -le 1 ]; then
      printf "%s MiB free in %s, ~%s MiB needed, and no old snapshot of %s left to forget\n" \
        "$((avail / 1024))" "$repo" "$((need / 1024))" "$HOST" >&2
      return 1
    fi
    printf "%s MiB free, ~%s MiB needed: forgetting the oldest of %s snapshots of %s\n" \
      "$((avail / 1024))" "$((need / 1024))" "$count" "$HOST"
    # Prune writes repacked data before deleting old packs: cap it to half the free space
    _restic_run --repo "$repo" forget --host "$HOST" --group-by '' --keep-last "$((count - 1))" \
      --prune --max-repack-size "$((avail / 2))K" || return 1
    before=$avail
    sync -f "$(_existing "$repo")" || true # Btrfs & co. report freed space only once committed
    avail=$(_avail_kib "$repo")
    # Deduplicated snapshots share most data: when forgetting one frees next to nothing, forgetting the
    # others won't either (the new data alone exceeds the free space), so stop instead of wiping history
    if [ $((avail - before)) -lt $((RESTIC_MARGIN_KIB / 4)) ]; then
      printf "Forgetting a snapshot freed only %s MiB, keeping the %s others of %s\n" \
        "$(((avail - before) / 1024))" "$((count - 1))" "$HOST" >&2
      return 1
    fi
  done
}

_bg_restic_copy() {
  log=$(mktemp "${TMPDIR:-/tmp}/backup-bg-XXXXXX.log")
  BG_LOGS="$BG_LOGS $log"
  # Without a terminal, restic only reports progress when given a rate: one line per 5s, read by _wait_bg
  if command -v setsid >/dev/null 2>&1; then
    # exec: $! must be the new session's leader for _cleanup to kill the whole group
    # shellcheck disable=SC2016
    _restic_env exec env RESTIC_PROGRESS_FPS=0.2 setsid sh -eu -c '
      local_repo="$1"
      remote_repo="$2"
      rclone_args="$3"
      cat_rc=0
      restic --repo "$remote_repo" --option "rclone.args=$rclone_args" cat config >/dev/null 2>&1 || cat_rc=$?
      if [ "$cat_rc" -eq 10 ]; then
        printf "Initializing remote restic repo at %s\n" "$remote_repo"
        restic --repo "$remote_repo" --option "rclone.args=$rclone_args" \
          init --quiet --from-repo "$local_repo" --copy-chunker-params
      elif [ "$cat_rc" -ne 0 ]; then
        printf "Error checking remote restic repo %s (exit %s); aborting copy\n" "$remote_repo" "$cat_rc" >&2
        exit "$cat_rc"
      fi
      restic --repo "$remote_repo" --option "rclone.args=$rclone_args" \
        --verbose copy --from-repo "$local_repo" --host "$4" latest
      # shellcheck disable=SC2086
      exec restic --repo "$remote_repo" --option "rclone.args=$rclone_args" \
        forget --host "$4" $5 --prune --max-repack-size 1G
    ' _ "$1" "rclone:$(_remote "$2" "$USER-restic")" "$RCLONE_SERVE $(_rclone_remote_flags "$2")" \
      "$HOST" "$RESTIC_KEEP" >"$log" 2>&1 &
  else
    (
      export RESTIC_PROGRESS_FPS=0.2
      _restic_copy_remote "$1" "$2"
    ) >"$log" 2>&1 &
  fi
  BG_PIDS="$BG_PIDS $!:$log:$(printf "%s" "$2" | tr '[:space:]' '_')" # Space-separated list
}

# Wait for the background jobs, showing the progress of one every 5s, each in turn
_wait_bg() {
  erase="" progress="[%s] %s\n"
  if [ -t 1 ]; then # Rewrite a single line, with wrapping disabled while printing it
    erase="\r\033[K"
    progress="$erase\033[?7l[%s] %s\033[?7h"
  fi
  while [ -n "$BG_PIDS" ]; do
    running=""
    for entry in $BG_PIDS; do
      pid=${entry%%:*}
      dest=${entry#*:}
      log=${dest%%:*}
      dest=${dest#*:}
      if kill -0 "$pid" 2>/dev/null; then
        running="$running $entry"
        # Last line of restic (packs) and last statistics of its rclone backend (bytes, speed)
        line=$(sed '/^[[:space:]]*$/d; /^rclone: .* NOTICE: .* ETA /d' "$log" | tail -n1)
        sent=$(sed -n 's/^rclone: .* NOTICE: *\(.* ETA .*\)/\1/p' "$log" | tail -n1)
        # shellcheck disable=SC2059
        printf "$progress" "$dest" "${line:-Connecting}${sent:+ | transferred $sent}"
        sleep 5
      elif wait "$pid"; then
        printf "${erase}[%s] Cloud copy finished\n" "$dest"
      else
        FAILED=$((FAILED + 1))
        printf "$erase\n--- Cloud copy to %s failed, log tail ---\n" "$dest" >&2
        tail -n 30 "$log" >&2 || true
      fi
    done
    BG_PIDS="$running"
  done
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
run_check="" # Only offered for restic repositories
run_clean="" # Only offered when ARCHIVE may be entirely backed up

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

  # Ask everything that can be before the long-running operations, act on the answers once they end
  if _prompt "Run restic check to verify integrity of $local_repo after the backup${1:+ and cloud copies}?" 5; then
    run_check=1
  fi
  if _prompt "Trash the content of $ARCHIVE once backed up${1:+ and copied to the cloud}?" 5; then
    run_clean=1
  fi

  repo_existed=""
  # Only compare full uncompressed source size against free space on initial backup
  # (existing repos are incremental/deduplicated: _restic_make_room estimates the actual increment)
  if [ -f "$local_repo/config" ]; then
    repo_existed=1
  else
    # Values in KiB; restic deduplicates so this is a pessimistic estimate
    avail=$(_avail_kib "$local_repo")
    used=$(_sources_kib)
    printf "Available: %s MiB, Needed (max initial): %s MiB\n" \
      "$((avail / 1024))" "$((used / 1024))"

    if [ "$avail" -le "$used" ]; then
      low_space=1
      used=$(_sources_kib --exclude-from="$EXCLUDE_LARGE") # du skips matched subtrees: the /** lines only repeat them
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
  if [ -n "$repo_existed" ] && ! _restic_make_room "$local_repo" &&
    ! _prompt "The new snapshot may not fit, back up anyway?"; then
    printf "Aborting\n"
    exit 1
  fi
  printf "Backing up incrementally to %s (restic)\n" "$local_repo"
  BACKUP_STAMP=$(mktemp "${TMPDIR:-/tmp}/backup-stamp-XXXXXX")
  if [ -n "$low_space" ]; then
    # shellcheck disable=SC2086
    _restic "$local_repo" --exclude-file="$EXCLUDE_LARGE" $IMPORTANT $ARCHIVE
    # *.large files in ARCHIVE were not saved, so don't offer to trash them
  else
    # shellcheck disable=SC2086
    _restic "$local_repo" $IMPORTANT $ARCHIVE
    # Excluded files (.git/**, *.local, *.ignore…) can be trashed even though they’re not backed up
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

_wait_bg

# After the cloud copies: restic check locks the repository exclusively, which their `copy --from-repo`
# read locks prevent until then (--retry-lock covers any other restic still finishing)
if [ -n "$run_check" ]; then
  _restic_run --repo "$local_repo" check --retry-lock 10m --read-data-subset=2% ||
    FAILED=$((FAILED + 1))
fi

if [ "$FAILED" -gt 0 ]; then
  printf "\n%s step(s) failed, archive cleanup disabled\n" "$FAILED" >&2
  exit 1
fi

if [ -z "$run_clean" ]; then
  printf "Archive cleanup not requested\n"
elif [ -z "$ARCHIVE_BACKED_UP" ]; then
  printf "Archive was not entirely backed up, cleanup skipped\n"
else
  printf "Trashing archive contents...\n"
  for dir in $ARCHIVE; do
    [ -d "$dir" ] || continue
    find "$dir/" -maxdepth 1 -mindepth 1 \
      ! -name '.stfolder' ! -name '.stignore' ! -name '.stversions' \
      ! -name '.stglobalignore' ! -name '.stglobalignore-small' \
      ! -name 'stignore' ! -name 'stignore.light' \
      ! -name '.ventoyignore' ! -name '0 *' \
      -exec sh -c '
        stamp="$1"
        shift
        for entry; do
          # Changed (ctime: Syncthing keeps mtimes, ctime cannot be set back) since the snapshot started:
          # possibly not in it, kept (Syncthing would propagate its deletion to every device)
          if [ -n "$(find "$entry" -cnewer "$stamp" -print -quit)" ]; then
            printf "Kept, changed since the backup started: %s\n" "$entry"
          else
            trash --verbose -- "$entry"
          fi
        done
      ' _ "$BACKUP_STAMP" {} +
  done
fi
