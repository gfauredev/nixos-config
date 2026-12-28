#!/bin/sh

set -eu
IMPORTANT="$HOME/author $HOME/collect"
ARCHIVE="$HOME/shelve"
CONFIG="${XDG_CONFIG_HOME:-$HOME/.config}"
EXCLUDE_COMMON="$CONFIG/backup/exclude-common.glob"
EXCLUDE_IMG="$CONFIG/backup/exclude-img.glob"
EXCLUDE_LARGE="$CONFIG/backup/exclude-large.glob" # *.large… (generated from sync.exclude like EXCLUDE_COMMON)
RUSTIC_COMMON="$CONFIG/backup/rustic-common.glob" # Same as the above, negated: rustic globs include by default
RUSTIC_LARGE="$CONFIG/backup/rustic-large.glob"

ARCHIVE_BACKED_UP="" # Only clean ARCHIVE once it has been saved
FAILED=0
STTY_SAVE=""
INHIBIT_PID=""
HOST=$(uname -n) # Each host only ever forgets its own snapshots
# Cloud copies are thinned with this policy; local repositories keep everything until space runs out
KEEP="${BACKUP_KEEP:---keep-daily 7 --keep-weekly 8 --keep-monthly 24 --keep-yearly 10}"
MARGIN_KIB="${BACKUP_MARGIN_KIB:-1048576}" # 1 GiB headroom for index/snapshot files and filesystem slack

_usage() {
  cat <<EOF
Usage: $(basename "$0") <destination> [cloud_destinations...]

  *drive* <remote>...        rclone sync IMPORTANT, copy ARCHIVE to each remote
  *back* <repo> [remote]...  rustic backup IMPORTANT + ARCHIVE to <repo> (oldest snapshots
                             forgotten only when the new one would not fit), then rustic copy
                             it to each remote through rclone, thinned by BACKUP_KEEP
  <path>                     rsync IMPORTANT to <path>
EOF
}

_cleanup() {
  if [ -n "$STTY_SAVE" ]; then stty "$STTY_SAVE" 2>/dev/null || true; fi
  if [ -n "$INHIBIT_PID" ]; then kill "$INHIBIT_PID" 2>/dev/null || true; fi
  rm -rf "$WORK"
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

# Ask the repositories' password once, unless already in the environment
_password() {
  RUSTIC_PASSWORD="${RUSTIC_PASSWORD:-${RESTIC_PASSWORD:-}}"
  if [ -z "$RUSTIC_PASSWORD" ] && [ -t 0 ]; then
    printf "\nPassword of %s: " "$repo"
    stty -echo
    IFS= read -r RUSTIC_PASSWORD
    stty echo
    echo
  fi
  export RUSTIC_PASSWORD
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

# WARN rustic exits with 0 even if files could not be read or a copy failed: also check that its log is empty
_rustic() {
  level="$1"
  shift
  : >"$WORK/log"
  rustic --log-file "$WORK/log" --log-level-logfile "$level" --repository "$repo" "$@"
}

_backup() {
  # shellcheck disable=SC2086
  _rustic warn backup --exclude-if-present CACHEDIR.TAG --glob-file "$RUSTIC_COMMON" "$@" $IMPORTANT $ARCHIVE
}

_avail_kib() {
  df -k --output=avail "$repo" | tail -n1 | tr -d ' '
}

# Whether the next snapshot fits in the local repository, extra arguments go to rustic
_fits() {
  avail=$(_avail_kib)
  # Cheap upper bound first: the dry run reads every new or changed file
  # shellcheck disable=SC2086
  need=$({ du -skc $IMPORTANT $ARCHIVE 2>/dev/null || true; } | tail -n1 | cut -f1)
  need=$((need + MARGIN_KIB))
  [ "$avail" -gt "$need" ] && return 0
  printf "Estimating the size of the next snapshot in %s\n" "$repo"
  need=$(_backup --dry-run --json "$@" | jq '.summary.data_added_packed / 1024 | ceil')
  need=$((need + MARGIN_KIB))
  [ "$avail" -gt "$need" ]
}

# Local repositories keep every snapshot while space allows: when the next one would not fit,
# forget this host's oldest ones (pruning the data only they referenced) until it does
_make_room() {
  _fits && return 0
  while [ "$avail" -le "$need" ]; do
    count=$(rustic --repository "$repo" snapshots --filter-host "$HOST" --json | jq '[.[].snapshots[]] | length')
    printf "%s MiB free in %s, ~%s MiB needed, %s snapshots of %s\n" \
      "$((avail / 1024))" "$repo" "$((need / 1024))" "$count" "$HOST"
    [ "$count" -gt 1 ] || return 1
    printf "Forgetting the oldest one\n"
    # Prune writes repacked data before deleting old packs: cap it to half the free space
    rustic --repository "$repo" forget --filter-host "$HOST" --group-by host --keep-last "$((count - 1))" \
      --prune --instant-delete --max-repack "$((avail / 2))KiB" || return 1
    before=$avail
    sync -f "$repo" || true # Btrfs & co. report freed space only once committed
    avail=$(_avail_kib)
    # Deduplicated snapshots share most data: when forgetting one frees next to nothing, forgetting the
    # others won't either (the new data alone exceeds the free space), so stop instead of wiping history
    if [ "$avail" -le "$need" ] && [ $((avail - before)) -lt $((MARGIN_KIB / 4)) ]; then
      printf "This freed only %s MiB, keeping the others\n" "$(((avail - before) / 1024))" >&2
      return 1
    fi
  done
}

# Copy this run's snapshot to a cloud remote, then thin this host's ones there. Only this one: copying all of
# them would re-upload those the retention forgot
_copy() {
  # The target of a copy can only be given as a profile, in which rustic does not substitute variables
  cat >"$WORK/cloud.toml" <<EOF
[repository]
repository = "rclone:$(_remote "$1" "$USER-restic")"
password-command = "printenv RUSTIC_PASSWORD"

[repository.options]
rclone-command = "rclone serve restic --addr localhost:0 $(_rclone_remote_flags "$1")"
EOF
  RUSTIC_PROGRESS_INTERVAL=5s _rustic error copy --filter-host "$HOST" --init --target "$WORK/cloud" latest || return 1
  [ ! -s "$WORK/log" ] || return 1
  # Bounded repacking per run: repacking a cloud repository downloads and re-uploads its packs
  # shellcheck disable=SC2086
  rustic --use-profile "$WORK/cloud" forget --filter-host "$HOST" $KEEP --prune --max-repack 1GiB
}

case "${1:-}" in
"" | -h | --help)
  _usage
  [ -n "${1:-}" ] || exit 1
  exit 0
  ;;
esac

[ -t 0 ] && STTY_SAVE=$(stty -g)
WORK=$(mktemp -d "${TMPDIR:-/tmp}/backup-XXXXXX") # rustic log, cloud profile and timestamp
trap _cleanup EXIT
trap 'exit 130' INT TERM HUP
_inhibit_start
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
  repo="$1"
  shift

  # Ask everything that can be before the long-running operations, act on the answers once they end
  run_check=""
  if [ ! -f "$repo/config" ] && ! _prompt "No repository at $repo, initialize one?"; then
    printf "Aborting\n"
    exit 1
  fi
  if _prompt "Check the integrity of $repo after the backup${1:+ and cloud copies}?" 5; then
    run_check=1
  fi
  if _prompt "Trash the content of $ARCHIVE once backed up${1:+ and copied to the cloud}?" 5; then
    run_clean=1
  fi
  _password
  [ -f "$repo/config" ] || rustic --repository "$repo" init

  large=""
  if ! _make_room; then
    printf "Space low on %s, excluding *.large\n" "$repo"
    large="--glob-file $RUSTIC_LARGE"
    # shellcheck disable=SC2086
    if ! _fits $large && ! _prompt "The new snapshot may still not fit, back up anyway?"; then
      printf "Aborting\n"
      exit 1
    fi
  fi

  printf "Backing up incrementally to %s\n" "$repo"
  touch "$WORK/stamp" # Archive entries changed since are never trashed
  # shellcheck disable=SC2086
  _backup $large
  if [ -s "$WORK/log" ]; then
    printf "Some files were not backed up, see the warnings above\n" >&2
    FAILED=$((FAILED + 1))
  elif [ -z "$large" ]; then
    # Excluded files (.git/**, *.local, *.ignore…) can be trashed even though they’re not backed up
    ARCHIVE_BACKED_UP=1
  fi

  for remote in "$@"; do
    printf "Copying the snapshot to %s\n" "$remote"
    if ! _copy "$remote"; then
      printf "Copy to %s failed\n" "$remote" >&2
      FAILED=$((FAILED + 1))
    fi
  done

  if [ -n "$run_check" ] && ! rustic --repository "$repo" check --read-data --read-data-subset 2%; then
    FAILED=$((FAILED + 1))
  fi
  ;;
*)
  printf "Backing up %s to %s\n" "$IMPORTANT" "$1"
  # shellcheck disable=SC2086
  _rsync $IMPORTANT "$1/"
  ;;
esac

if [ "$FAILED" -gt 0 ]; then
  printf "\n%s step(s) failed, archive cleanup disabled\n" "$FAILED" >&2
  exit 1
fi

# Date of the last complete backup, for the reminder (../../script/backup-reminder.sh)
STATE="${XDG_STATE_HOME:-$HOME/.local/state}/backup"
mkdir -p "$STATE"
date +%s >"$STATE/last"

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
      ' _ "$WORK/stamp" {} +
  done
fi
