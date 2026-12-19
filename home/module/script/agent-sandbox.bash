#!/usr/bin/env bash
# Hardened Bubblewrap + pasta launcher for AI coding agents (see mkAgent in ../sandbox.nix)
# Expects these variables, set by mkAgent before this script:
#   PROG EXE                 Wrapper name & sandboxed executable
#   EMPTY_DIR DASH_BIN ENV_BIN RESOLV_CONF   Store paths bound inside the sandbox
#   PROXY_BIN SYSTEMD_RUN    Egress proxy (agent-egress-proxy.py) & systemd-run executables
#   DENIED_PORTS             Array of host ports never forwarded (browser-only host services)
#   DEFAULT_ALLOW            Space-separated network allowances (sandbox.agentAllow & mkAgent allow)
#   DEFAULT_EXPOSE_PORTS     Port range "FIRST-LAST" exposed on the host loopback while bound ("none" for none)
#   DEFAULT_ENV              Space-separated env var names passed through (allowedEnvVars)
#   PROJECT_RULES            Array of RELPATH ALLOW EXPOSE_PORTS triples (sandbox.agentProjects; "-": default)
#   CREDENTIALS              Array of KEY_VAR URL_VAR UPSTREAM HEADER PREFIX quintuples (credentials)
#   LIMITS                   Array of systemd resource-control PROPERTY=VALUE (sandbox.agentLimits & mkAgent limits)
#   STATE_DIRS               Array of BASE RELPATH pairs (stateDirs)
#   STATE_FILES              Array of BASE RELPATH DEFAULT_CONTENT triples (stateFiles)
#   WORK_DIRS                Array of BASE RELPATH SOCKET_COUNT followed by SOCKET_COUNT SOURCE TARGET pairs (workDirs)
#   EXTRA_ENV                Array of NAME VALUE pairs (extraEnv)
# Users may extend the defaults per launch with AGENT_ALLOW, AGENT_ALLOW_ENV & AGENT_LIMITS ("none" disables
# limits), and override exposed ports with AGENT_EXPOSE_PORTS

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
# Validate a PORT[-PORT] range; $2 names the setting it comes from
check_ports() {
  local first="${1%-*}" last="${1#*-}"
  check_port "$first" "$2"
  check_port "$last" "$2"
  if [ "$((10#$first))" -gt "$((10#$last))" ]; then
    printf '%s: invalid port range in %s: %s\n' "$PROG" "$2" "$1" >&2
    exit 2
  fi
}

# Network allowances, from the defaults (sandbox.agentAllow & mkAgent allow), the projects containing $PWD
# (sandbox.agentProjects) & AGENT_ALLOW; nothing else is reachable:
# - PORT, localhost:PORT, 127.0.0.1:PORT or [::1]:PORT: host loopback port, forwarded into the sandbox's localhost
# - IPv4[/PREFIX][:PORT[-PORT]] or [IPv6[/PREFIX]]:PORT[-PORT] (or a bare IPv6[/PREFIX]): direct connections, LAN
#   or internet, every port unless limited (TCP & UDP)
# - NAME, *.NAME (its subdomains) or * (any host), port 443 unless :PORT[-PORT] or :* given: HTTPS (CONNECT)
#   through the egress proxy, to public addresses only
host_ports=()
direct_rules=""
direct_hosts=""
proxy_allow=""
add_allow() {
  local entry="$1" source="$2" family="" addr="" prefix="" ports="" rule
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
  elif [[ "$entry" =~ ^\[([0-9a-fA-F]*:[0-9a-fA-F]*:[0-9a-fA-F:]*)(/([0-9]{1,3}))?\]:([0-9]+(-[0-9]+)?)$ ]]; then
    family=ip6 addr="${BASH_REMATCH[1]}" prefix="${BASH_REMATCH[3]}" ports="${BASH_REMATCH[4]}"
  elif [[ "$entry" =~ ^([0-9a-fA-F]*:[0-9a-fA-F]*:[0-9a-fA-F:]*)(/([0-9]{1,3}))?$ ]]; then
    family=ip6 addr="${BASH_REMATCH[1]}" prefix="${BASH_REMATCH[3]}" ports=""
  elif [[ "$entry" =~ ^(\*|(\*\.)?[A-Za-z0-9]([A-Za-z0-9.-]*[A-Za-z0-9])?)(:([0-9]+(-[0-9]+)?|\*))?$ ]]; then
    if [ "${BASH_REMATCH[1],,}" = localhost ]; then
      printf '%s: localhost needs a port in %s (e.g. localhost:5432): %s\n' "$PROG" "$source" "$entry" >&2
      exit 2
    fi
    ports="${BASH_REMATCH[5]}"
    if [ -n "$ports" ] && [ "$ports" != "*" ]; then check_ports "$ports" "$source"; fi
    proxy_allow+="$entry"$'\n'
    return
  fi
  if [ "$family" = ip6 ] && [ -n "$prefix" ] && [ "$prefix" -gt 128 ]; then family=""; fi
  if [ -z "$family" ]; then
    printf '%s: invalid entry in %s (expected PORT, IP[/PREFIX][:PORT[-PORT]], [IPv6[/PREFIX]]:PORT[-PORT] or [*.]NAME[:PORT[-PORT]]): %s\n' \
      "$PROG" "$source" "$entry" >&2
    exit 2
  fi
  rule="    $family daddr $addr${prefix:+/$prefix}"
  if [ -n "$ports" ]; then
    check_ports "$ports" "$source"
    rule+=" meta l4proto { tcp, udp } th dport $ports"
  fi
  direct_rules+="$rule accept"$'\n'
  direct_hosts+=",$addr${prefix:+/$prefix}" # Never through the proxy (NO_PROXY)
}
# Add every space- or comma-separated entry of $1 (from $2)
add_allows() {
  local entries entry
  read -r -a entries <<<"${1//,/ }"
  for entry in "${entries[@]}"; do
    add_allow "$entry" "$2"
  done
}

add_allows "$DEFAULT_ALLOW" "sandbox.agentAllow or mkAgent allow"
expose_ports="$DEFAULT_EXPOSE_PORTS"
# Projects containing $PWD (sorted by path: the deepest one sets exposePorts)
for ((i = 0; i < ${#PROJECT_RULES[@]}; i += 3)); do
  project=$(realpath -m -- "$home_real/${PROJECT_RULES[i]}")
  case "$pwd_real/" in
  "$project"/*)
    add_allows "${PROJECT_RULES[i + 1]}" "sandbox.agentProjects.\"${PROJECT_RULES[i]}\""
    if [ "${PROJECT_RULES[i + 2]}" != "-" ]; then
      expose_ports="${PROJECT_RULES[i + 2]}"
    fi
    ;;
  esac
done
add_allows "${AGENT_ALLOW:-}" AGENT_ALLOW
expose_ports="${AGENT_EXPOSE_PORTS-$expose_ports}"

# Isolate network via pasta: nothing on the host is reachable but allowed host ports & the egress proxy
pasta_args=(
  --quiet
  --config-net
  --map-host-loopback none
  --map-guest-addr none
  --dns-forward 169.254.1.1
  -u none
  -U none
)

# Exposed port range ("FIRST-LAST", "none" disables): servers the agent starts there are reachable on the host's
# loopback only, each port only while bound (pasta scans every second). Inbound only: the agent reaches host ports
# only when allowed. Browser-only host service ports are excluded (never squatted)
case "$expose_ports" in
"" | none) pasta_args+=(-t none) ;;
*-*)
  check_ports "$expose_ports" "exposed ports"
  expose_spec="$((10#${expose_ports%-*}))-$((10#${expose_ports#*-}))"
  for denied in "${DENIED_PORTS[@]}"; do
    if [ "$denied" -ge "$((10#${expose_ports%-*}))" ] && [ "$denied" -le "$((10#${expose_ports#*-}))" ]; then
      expose_spec+=",~$denied"
    fi
  done
  # --host-lo-to-ns-lo: host loopback connections reach the sandbox's loopback, where dev servers usually listen
  pasta_args+=(--host-lo-to-ns-lo -t "%lo/$expose_spec,auto")
  ;;
*)
  printf '%s: invalid exposed port range (expected FIRST-LAST or none): %s\n' "$PROG" "$expose_ports" >&2
  exit 2
  ;;
esac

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
  pasta_args+=(-T "$port")
done

# Credential routes: when the host has KEY_VAR set, the agent gets a placeholder key & URL_VAR pointing to the
# egress proxy, which adds the real key on its way to the upstream (the host's URL_VAR if set)
key_placeholder=sandbox-egress-proxy-adds-the-real-key
routes=""
route_keys=()
route_vars=()
overridden_vars=" "
for ((i = 0; i < ${#CREDENTIALS[@]}; i += 5)); do
  key_var="${CREDENTIALS[i]}"
  url_var="${CREDENTIALS[i + 1]}"
  if [ -z "${!key_var:-}" ] || [ "${!key_var}" = "$key_placeholder" ]; then
    continue
  fi
  routes+="${!url_var:-${CREDENTIALS[i + 2]}}"$'\t'"${CREDENTIALS[i + 3]}"$'\t'"${CREDENTIALS[i + 4]}"$'\n'
  route_keys+=("EGRESS_KEY_${#route_vars[@]}=${!key_var}")
  route_vars+=("$key_var $url_var")
  overridden_vars+="$key_var $url_var "
done

# Reject everything leaving the sandbox (DNS included: the proxy resolves names) but loopback, where allowed host
# ports & the proxy are forwarded, and the allowed direct destinations
nft_rules=$(
  cat <<EOF
table inet agent-egress {
  chain output {
    type filter hook output priority filter; policy accept;
    oifname "lo" accept
    ct state established,related accept
    meta l4proto icmpv6 icmpv6 type { nd-neighbor-solicit, nd-neighbor-advert, nd-router-solicit } accept
${direct_rules}    reject with icmpx type admin-prohibited
  }
}
EOF
)

# Resource limits: run the sandbox in a transient systemd user scope (memory, tasks, CPU share)
scope_limits=("${LIMITS[@]}")
if [ "${AGENT_LIMITS:-}" = none ]; then
  scope_limits=()
elif [ -n "${AGENT_LIMITS:-}" ]; then
  read -r -a extra_limits <<<"${AGENT_LIMITS//,/ }"
  scope_limits+=("${extra_limits[@]}")
fi
scope=()
if [ "${#scope_limits[@]}" -gt 0 ]; then
  if [ -S "$XDG_RUNTIME_DIR/bus" ]; then
    scope=("$SYSTEMD_RUN" --user --scope --quiet --collect --unit "agent-$PROG-$$" --description "$PROG coding agent sandbox")
    for limit in "${scope_limits[@]}"; do
      if ! [[ "$limit" =~ ^[A-Za-z]+=[^[:space:]]+$ ]]; then
        printf '%s: invalid resource limit (expected PROPERTY=VALUE): %s\n' "$PROG" "$limit" >&2
        exit 2
      fi
      scope+=(--property "$limit")
    done
    scope+=(--)
  else
    printf '%s: no systemd user session bus, running without resource limits (AGENT_LIMITS=none hides this)\n' \
      "$PROG" >&2
  fi
fi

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
  --bind "$pwd_real" "$pwd_real"
  --chdir "$pwd_real"
)
# Environment of the agent, given to bwrap through --args (a file descriptor), never on a command line: pasta's and
# bwrap's are readable by every local user (/proc/PID/cmdline), and these hold API keys & the egress proxy token
env_args=(
  --setenv HOME "$home_real"
  --setenv XDG_CONFIG_HOME "$XDG_CONFIG_HOME"
  --setenv XDG_DATA_HOME "$XDG_DATA_HOME"
  --setenv XDG_STATE_HOME "$XDG_STATE_HOME"
  --setenv XDG_CACHE_HOME "$XDG_CACHE_HOME"
  --setenv SSL_CERT_FILE /etc/ssl/certs/ca-bundle.crt
  --setenv NIX_SSL_CERT_FILE /etc/ssl/certs/ca-bundle.crt
  --setenv GIT_OPTIONAL_LOCKS 0
)
if [ "${#work_dir_binds[@]}" -gt 0 ]; then
  env_args+=(--setenv XDG_RUNTIME_DIR "$XDG_RUNTIME_DIR")
  bwrap_args+=("${work_dir_binds[@]}")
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
  case "$overridden_vars" in
  *" $var "*) continue ;; # Credential routed through the egress proxy
  esac
  if [ -n "${!var+x}" ]; then
    env_args+=(--setenv "$var" "${!var}")
  fi
done
for ((i = 0; i < ${#EXTRA_ENV[@]}; i += 2)); do
  env_args+=(--setenv "${EXTRA_ENV[i]}" "${EXTRA_ENV[i + 1]}")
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

# Configuration that runs code or steers the agent (readOnlyPaths): read-only (a mount point can't be written,
# renamed nor deleted), created first when missing so the agent can't create it either. Symlinks are refused:
# the mount would land on their target, leaving the link itself replaceable
if [ "${AGENT_WRITABLE_CONFIG:-}" = 1 ]; then
  printf '%s: AGENT_WRITABLE_CONFIG=1, its configuration (hooks, plugins, MCP servers…) is writable this session\n' \
    "$PROG" >&2
else
  for ((i = 0; i < ${#READONLY_PATHS[@]}; i += 4)); do
    ro_path="$(base_dir "${READONLY_PATHS[i]}")/${READONLY_PATHS[i + 1]}"
    if [ -L "$ro_path" ]; then
      printf '%s: %s is a symlink, which the agent could replace: make it a regular file or directory\n' \
        "$PROG" "$ro_path" >&2
      exit 2
    elif [ ! -e "$ro_path" ]; then
      mkdir -p "$(dirname -- "$ro_path")"
      if [ "${READONLY_PATHS[i + 2]}" = dir ]; then
        mkdir "$ro_path"
      else
        printf '%s' "${READONLY_PATHS[i + 3]}" >"$ro_path"
      fi
    fi
    bwrap_args+=(--ro-bind "$ro_path" "$ro_path")
  done
fi

# Handle hidden entries under $PWD:
# - .git directories are mounted read-only with hooks & config/config.worktree shadowed
# - All other hidden files, directories, sockets, FIFOs, and in-tree symlink targets are shadowed
dotfiles_before=$(mktemp)
dotfiles_after=$(mktemp)
session_stamp=""
session_started=0
env_args_file=""
proxy_dir=""
proxy_pid=""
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
  if [ -n "$proxy_pid" ]; then
    # Closing its stdin stops the egress proxy, which then lists the destinations it denied
    exec {proxy_in}>&-
    denials=""
    while IFS=$'\t' read -r -t 5 -u "$proxy_out" target count reason; do
      denials+=$(printf '\n  %s (%s, %s×)' "$target" "$reason" "$count")
    done
    if [ -n "$denials" ]; then
      printf '\nNOTE (%s): egress denied this session (allow per launch with AGENT_ALLOW, per project with sandbox.agentProjects."<dir>".allow, log in %s):%s\n' \
        "$PROG" "$XDG_STATE_HOME/agent-sandbox/egress.log" "$denials" >&2
    fi
    if [ -s "$proxy_dir/err" ]; then
      printf '\nWARN (%s): egress proxy errors:\n%s\n' "$PROG" "$(cat "$proxy_dir/err")" >&2
    fi
  fi
  if [ -n "$proxy_dir" ]; then rm -rf "$proxy_dir"; fi
  if [ -n "$env_args_file" ]; then rm -f "$env_args_file"; fi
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

# Start the egress proxy (outside the sandbox, as its only way out): it exits when the launcher does (stdin EOF)
proxy_env=()
if [ -n "$proxy_allow" ] || [ -n "$routes" ]; then
  proxy_dir=$(mktemp -d)
  mkfifo "$proxy_dir/out"
  # Keys are exported inside the subshell only, never on a command line
  exec {proxy_in}> >(
    for assignment in "${route_keys[@]}"; do export "${assignment?}"; done
    EGRESS_ALLOW="$proxy_allow" EGRESS_ROUTES="$routes" EGRESS_LOG="$XDG_STATE_HOME/agent-sandbox/egress.log" \
      EGRESS_LABEL="$PROG:${pwd_real/#"$home_real"/\~}" exec "$PROXY_BIN" >"$proxy_dir/out" 2>"$proxy_dir/err"
  )
  started_pid=$!
  exec {proxy_out}<"$proxy_dir/out"
  if ! read -r -t 10 -u "$proxy_out" proxy_port proxy_token; then
    printf '%s: egress proxy failed to start:\n%s\n' "$PROG" "$(cat "$proxy_dir/err")" >&2
    exit 2
  fi
  proxy_pid=$started_pid
  pasta_args+=(-T "$proxy_port")
  proxy_url="http://127.0.0.1:$proxy_port"
  no_proxy="localhost,127.0.0.1,::1$direct_hosts"
  proxy_env=(
    --setenv HTTPS_PROXY "$proxy_url" --setenv https_proxy "$proxy_url"
    --setenv HTTP_PROXY "$proxy_url" --setenv http_proxy "$proxy_url"
    --setenv NO_PROXY "$no_proxy" --setenv no_proxy "$no_proxy"
    --setenv NODE_USE_ENV_PROXY 1 # Node.js >= 24 built-in fetch & http
  )
  for ((i = 0; i < ${#route_vars[@]}; i++)); do
    read -r key_var url_var <<<"${route_vars[i]}"
    proxy_env+=(--setenv "$key_var" "$key_placeholder" --setenv "$url_var" "$proxy_url/$proxy_token/$i")
  done
  env_args+=("${proxy_env[@]}")
else
  exec {proxy_in}>/dev/null {proxy_out}</dev/null # Closed for pasta below either way
fi
if [ "$forwarded_ports" = " " ] && [ -z "$proxy_pid" ]; then
  pasta_args+=(-T none)
fi

# Apply nftables egress rules inside pasta's user+netns (fail-closed) before bwrap drops all capabilities.
# bwrap starts with an empty environment: it stays PID 1 in the sandbox, where the agent can read its original
# environment in /proc/1/environ (--clearenv only clears the child's), so it must never hold the launcher's
# The environment goes through a private file (pasta closes inherited descriptors), opened as fd 3 then deleted
# before bwrap reads it (--args, after --clearenv: bwrap applies them in order) and closes it
env_dir="$XDG_RUNTIME_DIR" # Private tmpfs (0700), else a 0600 file in TMPDIR
if [ ! -d "$env_dir" ] || [ ! -w "$env_dir" ]; then env_dir="${TMPDIR:-/tmp}"; fi
env_args_file=$(umask 077 && mktemp -p "$env_dir" agent-env.XXXXXX)
printf '%s\0' "${env_args[@]}" >"$env_args_file"
bwrap_args+=(--args 3)
session_started=1
rc=0
# shellcheck disable=SC2016
"${scope[@]}" pasta "${pasta_args[@]}" -- sh -eu -c '
  printf "%s\n" "$1" | nft -f -
  exec 3<"$2"
  rm -f "$2"
  shift 2
  exec env -i "$(command -v bwrap)" "$@"
' _ "$nft_rules" "$env_args_file" "${bwrap_args[@]}" -- "$EXE" "$@" {proxy_in}>&- {proxy_out}<&- || rc=$?
exit "$rc"
