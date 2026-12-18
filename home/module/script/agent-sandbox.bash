#!/usr/bin/env bash
# Hardened Bubblewrap + pasta launcher for AI coding agents (see mkAgent in ../sandbox.nix)
# Expects these variables, set by mkAgent before this script:
#   PROG EXE                 Wrapper name & sandboxed executable
#   EMPTY_DIR DASH_BIN ENV_BIN RESOLV_CONF   Store paths bound inside the sandbox
#   DENIED_PORTS             Array of host ports never forwarded (browser-only host services)
#   DEFAULT_PORTS            Space-separated host ports always forwarded (allowLocalPorts)
#   DEFAULT_DEV_PORTS        Development port range "FIRST-LAST" forwarded on demand both ways ("" for none)
#   DEFAULT_LAN DEFAULT_ENV  Space-separated LAN destinations (allowLanCidrs) & env var names (allowedEnvVars)
#   PROJECT_RULES            Array of RELPATH ALLOW DEV_PORTS triples (sandbox.agentProjects; "-" for default devPorts)
#   STATE_DIRS               Array of BASE RELPATH pairs (stateDirs)
#   STATE_FILES              Array of BASE RELPATH DEFAULT_CONTENT triples (stateFiles)
#   WORK_DIRS                Array of BASE RELPATH SOCKET_COUNT followed by SOCKET_COUNT SOURCE TARGET pairs (workDirs)
#   EXTRA_ENV                Array of NAME VALUE pairs (extraEnv)
# Users may extend the defaults with AGENT_ALLOW (AGENT_ALLOW_PORTS & AGENT_ALLOW_LAN are aliases), AGENT_ALLOW_ENV,
# and override development ports with AGENT_DEV_PORTS

pwd_real=$(realpath -e "$PWD")
home_real=$(realpath -e "$HOME")
outer_uid=$(id -u)
outer_gid=$(id -g)

XDG_CONFIG_HOME="${XDG_CONFIG_HOME:-$home_real/.config}"
XDG_DATA_HOME="${XDG_DATA_HOME:-$home_real/.local/share}"
XDG_STATE_HOME="${XDG_STATE_HOME:-$home_real/.local/state}"
XDG_CACHE_HOME="${XDG_CACHE_HOME:-$home_real/.cache}"
XDG_RUNTIME_DIR="${XDG_RUNTIME_DIR:-/run/user/$outer_uid}"

# Resolve a stateDirs/stateFiles/workDirs base name (validated at evaluation time by mkAgent)
base_dir() {
  case "$1" in
  home) printf '%s' "$home_real" ;;
  xdgConfig) printf '%s' "$XDG_CONFIG_HOME" ;;
  xdgData) printf '%s' "$XDG_DATA_HOME" ;;
  xdgState) printf '%s' "$XDG_STATE_HOME" ;;
  xdgCache) printf '%s' "$XDG_CACHE_HOME" ;;
  *)
    printf '%s: invalid base directory: %s\n' "$PROG" "$1" >&2
    exit 2
    ;;
  esac
}

# Only the exact directories listed in workDirs skip the location checks, never their subdirectories
exempt_pwd=0
work_dir_binds=()
i=0
while [ "$i" -lt "${#WORK_DIRS[@]}" ]; do
  work_dir="$(base_dir "${WORK_DIRS[i]}")/${WORK_DIRS[i + 1]}"
  socket_count="${WORK_DIRS[i + 2]}"
  i=$((i + 3))
  is_work_dir=0
  if [ "$pwd_real" = "$(realpath -m -- "$work_dir")" ]; then
    exempt_pwd=1
    is_work_dir=1
  fi
  for ((j = 0; j < socket_count; j++)); do
    if [ "$is_work_dir" -eq 1 ]; then
      work_dir_binds+=(--ro-bind-try "$XDG_RUNTIME_DIR/${WORK_DIRS[i]}" "$XDG_RUNTIME_DIR/${WORK_DIRS[i + 1]}")
    fi
    i=$((i + 2))
  done
done

if [ "$exempt_pwd" -eq 0 ]; then
  case "$pwd_real" in
  "$home_real"/*/*) ;;
  *)
    printf '%s: refusing to run in %s (must be at least two levels below %s, e.g. ~/author/project)\n' \
      "$PROG" "$pwd_real" "$home_real" >&2
    exit 1
    ;;
  esac

  rel_pwd="${pwd_real#"$home_real"/}"
  case "$rel_pwd" in
  .* | */.*)
    printf '%s: refusing to run inside a hidden directory (%s)\n' "$PROG" "$pwd_real" >&2
    exit 1
    ;;
  esac
fi

# Validate a port number (1-65535); $2 names the setting it comes from
check_port() {
  case "$1" in
  *[!0-9]* | "")
    printf '%s: invalid port in %s: %s\n' "$PROG" "$2" "$1" >&2
    exit 2
    ;;
  esac
  if [ "$1" -lt 1 ] || [ "$1" -gt 65535 ]; then
    printf '%s: port out of range (1-65535) in %s: %s\n' "$PROG" "$2" "$1" >&2
    exit 2
  fi
}

# Network allowances, from mkAgent defaults, the project (sandbox.agentProjects) & AGENT_ALLOW* variables:
# - PORT, localhost:PORT, 127.0.0.1:PORT or [::1]:PORT: host loopback port, forwarded into the sandbox's localhost
# - IPv4[/PREFIX][:PORT[-PORT]] or [IPv6[/PREFIX]]:PORT[-PORT] (or a bare IPv6[/PREFIX]): LAN destination
#   otherwise blocked, every port unless limited (TCP & UDP)
host_ports=()
lan_allow_rules=""
add_allow() {
  local entry="$1" source="$2" family="" addr="" prefix="" ports="" first last rule
  case "$entry" in
  "") return ;;
  *[!0-9]*) ;;
  *)
    host_ports+=("$entry")
    return
    ;;
  esac
  if [[ "$entry" =~ ^(localhost|127\.[0-9]+\.[0-9]+\.[0-9]+|\[::1\]):([0-9]+)$ ]]; then
    host_ports+=("${BASH_REMATCH[2]}")
    return
  elif [[ "$entry" =~ ^(([0-9]{1,3}\.){3}[0-9]{1,3})(/([0-9]{1,2}))?(:([0-9]+(-[0-9]+)?))?$ ]]; then
    family=ip addr="${BASH_REMATCH[1]}" prefix="${BASH_REMATCH[4]}" ports="${BASH_REMATCH[6]}"
    if [ -n "$prefix" ] && [ "$prefix" -gt 32 ]; then family=""; fi
  elif [[ "$entry" =~ ^\[([0-9a-fA-F:]*:[0-9a-fA-F:]*)(/([0-9]{1,3}))?\]:([0-9]+(-[0-9]+)?)$ ]]; then
    family=ip6 addr="${BASH_REMATCH[1]}" prefix="${BASH_REMATCH[3]}" ports="${BASH_REMATCH[4]}"
  elif [[ "$entry" =~ ^([0-9a-fA-F:]*:[0-9a-fA-F:]*)(/([0-9]{1,3}))?$ ]]; then
    family=ip6 addr="${BASH_REMATCH[1]}" prefix="${BASH_REMATCH[3]}" ports=""
  fi
  if [ "$family" = ip6 ] && [ -n "$prefix" ] && [ "$prefix" -gt 128 ]; then family=""; fi
  if [ -z "$family" ]; then
    printf '%s: invalid entry in %s (expected PORT, IP[/PREFIX][:PORT[-PORT]] or [IPv6[/PREFIX]]:PORT[-PORT]): %s\n' \
      "$PROG" "$source" "$entry" >&2
    exit 2
  fi
  rule="    $family daddr $addr${prefix:+/$prefix}"
  if [ -n "$ports" ]; then
    first="${ports%-*}"
    last="${ports#*-}"
    check_port "$first" "$source"
    check_port "$last" "$source"
    if [ "$first" -gt "$last" ]; then
      printf '%s: invalid port range in %s: %s\n' "$PROG" "$source" "$entry" >&2
      exit 2
    fi
    rule+=" meta l4proto { tcp, udp } th dport $ports"
  fi
  lan_allow_rules+="$rule accept"$'\n'
}
# Add every space- or comma-separated entry of $1 (from $2)
add_allows() {
  local entries entry
  read -r -a entries <<<"${1//,/ }"
  for entry in "${entries[@]}"; do
    add_allow "$entry" "$2"
  done
}

add_allows "$DEFAULT_PORTS $DEFAULT_LAN" mkAgent
dev_ports="$DEFAULT_DEV_PORTS"
# Projects containing $PWD (sorted by path: the deepest one sets devPorts)
for ((i = 0; i < ${#PROJECT_RULES[@]}; i += 3)); do
  project=$(realpath -m -- "$home_real/${PROJECT_RULES[i]}")
  case "$pwd_real/" in
  "$project"/*)
    add_allows "${PROJECT_RULES[i + 1]}" "sandbox.agentProjects.\"${PROJECT_RULES[i]}\""
    if [ "${PROJECT_RULES[i + 2]}" != "-" ]; then
      dev_ports="${PROJECT_RULES[i + 2]}"
    fi
    ;;
  esac
done
add_allows "${AGENT_ALLOW_PORTS:-}" AGENT_ALLOW_PORTS
add_allows "${AGENT_ALLOW_LAN:-}" AGENT_ALLOW_LAN
add_allows "${AGENT_ALLOW:-}" AGENT_ALLOW
dev_ports="${AGENT_DEV_PORTS-$dev_ports}"

# Isolate network via pasta: host localhost is blocked by default, but for allowed host ports & the development range
pasta_args=(
  --quiet
  --config-net
  --map-host-loopback none
  --map-guest-addr none
  --dns-forward 169.254.1.1
  -u none
  -U none
)

# Development port range ("FIRST-LAST", "none" disables), forwarded only while bound:
# - sandbox -> host: host dev servers listening in the range are reachable from the sandbox's localhost
# - host -> sandbox: dev servers the agent starts in the range are reachable on the host's loopback only
# Browser-only host services are excluded both ways (never reachable, never squatted)
dev_first=0
dev_last=0
case "$dev_ports" in
"" | none) ;;
*-*)
  dev_first="${dev_ports%%-*}"
  dev_last="${dev_ports#*-}"
  check_port "$dev_first" "development ports"
  check_port "$dev_last" "development ports"
  if [ "$dev_first" -gt "$dev_last" ]; then
    printf '%s: invalid development port range (first > last): %s\n' "$PROG" "$dev_ports" >&2
    exit 2
  fi
  ;;
*)
  printf '%s: invalid development port range (expected FIRST-LAST or none): %s\n' "$PROG" "$dev_ports" >&2
  exit 2
  ;;
esac
if [ "$dev_first" -gt 0 ]; then
  dev_spec="$dev_first-$dev_last"
  for denied in "${DENIED_PORTS[@]}"; do
    if [ "$denied" -ge "$dev_first" ] && [ "$denied" -le "$dev_last" ]; then
      dev_spec+=",~$denied"
    fi
  done
  # --host-lo-to-ns-lo: host loopback connections reach the sandbox's loopback, where dev servers usually listen
  pasta_args+=(--host-lo-to-ns-lo -t "%lo/$dev_spec,auto" -T "$dev_spec,auto")
else
  pasta_args+=(-t none)
fi

has_ports=$((dev_first > 0))
forwarded_ports=" "
for port in "${host_ports[@]}"; do
  check_port "$port" "allowed host ports"
  port=$((10#$port)) # Normalize (leading zeros) before deduplicating
  case "$forwarded_ports" in
  *" $port "*) continue ;; # Allowed twice (pasta refuses overlapping rules)
  esac
  forwarded_ports+="$port "
  for denied in "${DENIED_PORTS[@]}"; do
    if [ "$port" -eq "$denied" ]; then
      printf '%s: port %s is a browser-only host service (Syncthing/ActivityWatch/LanguageTool), refusing\n' \
        "$PROG" "$port" >&2
      exit 2
    fi
  done
  if [ "$port" -ge "$dev_first" ] && [ "$port" -le "$dev_last" ]; then
    continue # Already forwarded by the development range (pasta refuses overlapping rules)
  fi
  pasta_args+=(-T "$port")
  has_ports=1
done
if [ "$has_ports" -eq 0 ]; then
  pasta_args+=(-T none)
fi

# Block all LAN/RFC1918/CGNAT/link-local/ULA egress inside pasta netns but for the allowed destinations
nft_rules=$(
  cat <<EOF
table inet agent-egress {
  chain output {
    type filter hook output priority filter; policy accept;
    oifname "lo" accept
    ip daddr 169.254.1.1 meta l4proto { tcp, udp } th dport 53 accept
    meta l4proto icmpv6 icmpv6 type { nd-neighbor-solicit, nd-neighbor-advert, nd-router-solicit } accept
${lan_allow_rules}    ip daddr { 0.0.0.0/8, 10.0.0.0/8, 100.64.0.0/10, 169.254.0.0/16, 172.16.0.0/12, 192.0.0.0/24, 192.168.0.0/16, 198.18.0.0/15, 224.0.0.0/4, 240.0.0.0/4 } reject with icmp type admin-prohibited
    ip6 daddr { ::/128, 100::/64, 64:ff9b::0.0.0.0/104, 64:ff9b::10.0.0.0/104, 64:ff9b::100.64.0.0/106, 64:ff9b::127.0.0.0/104, 64:ff9b::169.254.0.0/112, 64:ff9b::172.16.0.0/108, 64:ff9b::192.0.0.0/120, 64:ff9b::192.168.0.0/112, 64:ff9b::198.18.0.0/111, 64:ff9b::224.0.0.0/100, 64:ff9b::240.0.0.0/100, 64:ff9b:1::/48, fc00::/7, fe80::/10, ff00::/8, ::ffff:0.0.0.0/104, ::ffff:10.0.0.0/104, ::ffff:100.64.0.0/106, ::ffff:127.0.0.0/104, ::ffff:169.254.0.0/112, ::ffff:172.16.0.0/108, ::ffff:192.0.0.0/120, ::ffff:192.168.0.0/112, ::ffff:198.18.0.0/111, ::ffff:224.0.0.0/100, ::ffff:240.0.0.0/100 } reject with icmpv6 type admin-prohibited
  }
}
EOF
)

bwrap_args=(
  --unshare-user
  --uid "$outer_uid"
  --gid "$outer_gid"
  --cap-drop ALL
  --unshare-ipc
  --unshare-pid
  --unshare-uts
  --unshare-cgroup-try
  --die-with-parent
  --new-session
  --clearenv
  --proc /proc
  --dev /dev
  --tmpfs /tmp
  --ro-bind /nix/store /nix/store
  --ro-bind "$DASH_BIN" /bin/sh
  --ro-bind "$ENV_BIN" /usr/bin/env
  --ro-bind-try /run/current-system/sw/bin /run/current-system/sw/bin
  --ro-bind-try "$home_real/.nix-profile/bin" "$home_real/.nix-profile/bin"
  --ro-bind-try "/etc/profiles/per-user/${USER:-$(id -un)}/bin" "/etc/profiles/per-user/${USER:-$(id -un)}/bin"
  --ro-bind-try /etc/static/ssl /etc/static/ssl
  --ro-bind-try /etc/static/localtime /etc/static/localtime
  --ro-bind-try /etc/static/zoneinfo /etc/static/zoneinfo
  --ro-bind-try /etc/static/nsswitch.conf /etc/static/nsswitch.conf
  --ro-bind-try /etc/ssl/certs /etc/ssl/certs
  --ro-bind "$RESOLV_CONF" /etc/resolv.conf
  --ro-bind-try /etc/hosts /etc/hosts
  --ro-bind-try /etc/passwd /etc/passwd
  --ro-bind-try /etc/group /etc/group
  --ro-bind-try /etc/nsswitch.conf /etc/nsswitch.conf
  --ro-bind-try /etc/localtime /etc/localtime
  --ro-bind-try /etc/zoneinfo /etc/zoneinfo
  --ro-bind-try /run/current-system/sw/lib/locale /run/current-system/sw/lib/locale
  --ro-bind-try "$XDG_CONFIG_HOME/git/config" "$XDG_CONFIG_HOME/git/config"
  --ro-bind-try "$XDG_CONFIG_HOME/git/ignore" "$XDG_CONFIG_HOME/git/ignore"
  --setenv HOME "$home_real"
  --setenv XDG_CONFIG_HOME "$XDG_CONFIG_HOME"
  --setenv XDG_DATA_HOME "$XDG_DATA_HOME"
  --setenv XDG_STATE_HOME "$XDG_STATE_HOME"
  --setenv XDG_CACHE_HOME "$XDG_CACHE_HOME"
  --setenv SSL_CERT_FILE /etc/ssl/certs/ca-bundle.crt
  --setenv NIX_SSL_CERT_FILE /etc/ssl/certs/ca-bundle.crt
  --setenv GIT_OPTIONAL_LOCKS 0
  --bind "$pwd_real" "$pwd_real"
  --chdir "$pwd_real"
)
if [ "${#work_dir_binds[@]}" -gt 0 ]; then
  bwrap_args+=(--setenv XDG_RUNTIME_DIR "$XDG_RUNTIME_DIR" "${work_dir_binds[@]}")
fi

# Explicit environment allowlist (prevents leaking direnv / .env / shell secrets)
allowed_vars=(
  PATH USER LOGNAME TERM COLORTERM LANG
  LC_ALL LC_CTYPE LC_MESSAGES LC_TIME LC_NUMERIC LC_COLLATE
  EDITOR VISUAL NO_COLOR FORCE_COLOR
)
raw_env="$DEFAULT_ENV ${AGENT_ALLOW_ENV:-}"
raw_env="${raw_env//,/ }"
read -r -a extra_env_list <<<"$raw_env"
for var in "${extra_env_list[@]}"; do
  case "$var" in
  [A-Za-z_][A-Za-z0-9_]*) allowed_vars+=("$var") ;;
  *)
    printf '%s: invalid AGENT_ALLOW_ENV name: %s\n' "$PROG" "$var" >&2
    exit 2
    ;;
  esac
done
for var in "${allowed_vars[@]}"; do
  if [ -n "${!var+x}" ]; then
    bwrap_args+=(--setenv "$var" "${!var}")
  fi
done
for ((i = 0; i < ${#EXTRA_ENV[@]}; i += 2)); do
  bwrap_args+=(--setenv "${EXTRA_ENV[i]}" "${EXTRA_ENV[i + 1]}")
done

# Mount only the agent's own state directories & files
for ((i = 0; i < ${#STATE_DIRS[@]}; i += 2)); do
  state_dir="$(base_dir "${STATE_DIRS[i]}")/${STATE_DIRS[i + 1]}"
  mkdir -p "$state_dir"
  bwrap_args+=(--bind "$state_dir" "$state_dir")
done
for ((i = 0; i < ${#STATE_FILES[@]}; i += 3)); do
  state_file="$(base_dir "${STATE_FILES[i]}")/${STATE_FILES[i + 1]}"
  mkdir -p "$(dirname -- "$state_file")"
  if [ ! -e "$state_file" ]; then
    printf '%s' "${STATE_FILES[i + 2]}" >"$state_file"
    chmod 0600 "$state_file"
  fi
  bwrap_args+=(--bind "$state_file" "$state_file")
done

# Handle hidden entries under $PWD:
# - .git directories are mounted read-only with hooks & config/config.worktree shadowed
# - All other hidden files, directories, sockets, FIFOs, and in-tree symlink targets are shadowed
dotfiles_before=$(mktemp)
dotfiles_after=$(mktemp)
session_stamp=""
session_started=0
# shellcheck disable=SC2329
cleanup() {
  if [ "$session_started" -eq 1 ]; then
    # Warn if the agent created new hidden entries (e.g. .helix/languages.toml, .envrc, .pre-commit-config.yaml)
    find "$pwd_real" -mindepth 1 \
      \( -type d \( -name node_modules -o -name target -o -name __pycache__ \) -prune \) -o \
      \( -name '.*' -prune -print \) | LC_ALL=C sort >"$dotfiles_after" || true
    new_dotfiles=$(LC_ALL=C comm -13 "$dotfiles_before" "$dotfiles_after" || true)
    if [ -n "$new_dotfiles" ]; then
      printf '\nWARN (%s): new hidden path(s) created in workspace (inspect before opening in hx/direnv/git):\n%s\n' \
        "$PROG" "$new_dotfiles" >&2
    fi

    # direnv trusts only the .envrc content, but `use flake` evaluates flake.nix/devShell shellHook
    # unsandboxed on the next `cd`: revoke every ancestor allow when the agent touched Nix env files
    changed_env=$(find "$pwd_real" -mindepth 1 \
      \( -type d \( -name node_modules -o -name target -o -name __pycache__ -o -name '.*' \) -prune \) -o \
      \( \( -type f -o -type l \) \( -name '*.nix' -o -name flake.lock -o -name 'devenv.*' -o -name devshell.toml \) \
      -cnewer "$session_stamp" -print \) 2>/dev/null || true)
    if [ -n "$changed_env" ]; then
      rc_dir="$pwd_real"
      while [ "$rc_dir" != "$home_real" ] && [ "$rc_dir" != / ]; do
        if [ -f "$rc_dir/.envrc" ]; then
          direnv deny "$rc_dir/.envrc" 2>/dev/null || true
          printf '\nWARN (%s): Nix environment file(s) changed, direnv allow revoked for %s (review, then run "direnv allow"):\n%s\n' \
            "$PROG" "$rc_dir/.envrc" "$changed_env" >&2
        fi
        rc_dir=$(dirname -- "$rc_dir")
      done
    fi
  fi
  rm -f "$dotfiles_before" "$dotfiles_after" "$session_stamp"
}
trap cleanup EXIT
# Do not trap INT: Bash's WCE runs EXIT cleanup if the agent dies on SIGINT, while preserving exit 0
# when an interactive agent catches Ctrl-C (e.g. cancelling a prompt) and exits normally later
trap 'exit 129' HUP
trap 'exit 143' TERM

while IFS= read -r -d "" entry; do
  printf '%s\n' "$entry" >>"$dotfiles_before"
  base=$(basename -- "$entry")
  if [ ! -L "$entry" ] && [ -d "$entry" ] && [ "$base" = ".git" ]; then
    bwrap_args+=(--ro-bind "$entry" "$entry")
    [ ! -L "$entry/hooks" ] && [ -d "$entry/hooks" ] && bwrap_args+=(--ro-bind "$EMPTY_DIR" "$entry/hooks")
    [ ! -L "$entry/config" ] && [ -f "$entry/config" ] && bwrap_args+=(--ro-bind /dev/null "$entry/config")
    [ ! -L "$entry/config.worktree" ] && [ -f "$entry/config.worktree" ] && bwrap_args+=(--ro-bind /dev/null "$entry/config.worktree")
    for subdir in "$entry/modules" "$entry/worktrees"; do
      if [ ! -L "$subdir" ] && [ -d "$subdir" ]; then
        while IFS= read -r -d "" sub; do
          [ ! -L "$sub" ] || continue
          sub_base=$(basename -- "$sub")
          if [ "$sub_base" = "hooks" ] && [ -d "$sub" ]; then
            bwrap_args+=(--ro-bind "$EMPTY_DIR" "$sub")
          elif { [ "$sub_base" = "config" ] || [ "$sub_base" = "config.worktree" ]; } && [ -f "$sub" ]; then
            bwrap_args+=(--ro-bind /dev/null "$sub")
          fi
        done < <(find "$subdir" \( -name hooks -o -name config -o -name config.worktree \) -print0)
      fi
    done
  elif [ -L "$entry" ]; then
    target_real=$(realpath -e "$entry" 2>/dev/null || true)
    case "$target_real" in
    "$pwd_real"/*)
      if [ -d "$target_real" ]; then
        bwrap_args+=(--ro-bind "$EMPTY_DIR" "$target_real")
      elif [ -f "$target_real" ] || [ -S "$target_real" ] || [ -p "$target_real" ]; then
        bwrap_args+=(--ro-bind /dev/null "$target_real")
      fi
      ;;
    esac
  elif [ -d "$entry" ]; then
    bwrap_args+=(--ro-bind "$EMPTY_DIR" "$entry")
  elif [ -f "$entry" ] || [ -S "$entry" ] || [ -p "$entry" ]; then
    bwrap_args+=(--ro-bind /dev/null "$entry")
  fi
done < <(
  find "$pwd_real" -mindepth 1 \
    \( -type d \( -name node_modules -o -name target -o -name __pycache__ \) -prune \) -o \
    \( -name '.*' -prune -print0 \)
)
LC_ALL=C sort -o "$dotfiles_before" "$dotfiles_before"
# Reference time for the direnv check in cleanup() (compared to ctime, which the agent cannot backdate)
session_stamp=$(mktemp)

# Apply nftables LAN egress block inside pasta's user+netns (fail-closed) before bwrap drops all capabilities
session_started=1
rc=0
# shellcheck disable=SC2016
pasta "${pasta_args[@]}" -- sh -eu -c '
  printf "%s\n" "$1" | nft -f -
  shift
  exec bwrap "$@"
' _ "$nft_rules" "${bwrap_args[@]}" -- "$EXE" "$@" || rc=$?
exit "$rc"
