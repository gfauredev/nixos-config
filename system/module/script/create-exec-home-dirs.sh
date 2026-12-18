#!/bin/sh
# Create the execHomeDirs of every user as real, user-owned directories inside their home (never through symlinks),
# so their exec bind mounts can't be redirected. Expects:
#   EXEC_HOME_USERS  One "USER<TAB>GROUP<TAB>HOME" line per user
#   EXEC_HOME_DIRS   One path relative to each home per line, every parent listed before its children

ensure_safe_dir() {
  user="$1"
  home_real="$2"
  target="$3"

  if [ -L "$target" ]; then
    printf 'create-exec-home-dirs: refusing symlinked execHomeDir component: %s\n' "$target" >&2
    exit 1
  fi
  if [ ! -e "$target" ]; then
    runuser -u "$user" -- mkdir -m 0700 "$target"
  fi
  if [ -L "$target" ] || [ ! -d "$target" ]; then
    printf 'create-exec-home-dirs: expected real directory at %s\n' "$target" >&2
    exit 1
  fi
  target_real=$(realpath -e "$target")
  case "$target_real" in
  "$home_real"/*) ;;
  *)
    printf 'create-exec-home-dirs: %s resolves outside %s (%s)\n' "$target" "$home_real" "$target_real" >&2
    exit 1
    ;;
  esac
}

tab=$(printf '\t')
while IFS="$tab" read -r user group home; do
  [ -n "$user" ] || continue
  if [ -L "$home" ]; then
    printf 'create-exec-home-dirs: refusing symlinked home directory: %s\n' "$home" >&2
    exit 1
  fi
  if [ ! -d "$home" ]; then
    install -d -m 0700 -o "$user" -g "$group" "$home"
  fi
  home_real=$(realpath -e "$home")
  while IFS= read -r rel; do
    [ -n "$rel" ] || continue
    ensure_safe_dir "$user" "$home_real" "$home/$rel" </dev/null
  done <<EOF_DIRS
$EXEC_HOME_DIRS
EOF_DIRS
done <<EOF_USERS
$EXEC_HOME_USERS
EOF_USERS
