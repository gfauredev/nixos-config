#!/bin/sh
# Guided interactive NixOS installation from the live ISO (its `cfg` command), following the README setup steps:
# network or offline cache, host choice, Secure Boot readiness, disks (disko or by hand), hardware configuration,
# Secure Boot & sops-nix keys, nixos-install, Home Manager homes, then the post-install steps.
# Every step but the host choice can be skipped, the script can be rerun: steps already done default to skip.
set -eu

usage() {
  printf 'Usage: cfg [--flake FLAKE] [--cache DIR] [--age-key FILE] [--sb-keys DIR] [HOST]\n'
  printf '  --flake FLAKE   Flake to install from (default: the one exported with the offline cache, all its inputs\n'
  printf '                  included, else /etc/nix-flake, embedded in this ISO)\n'
  printf '  --cache DIR     Offline binary cache from nix-cache-export (default: detected on mounted media)\n'
  printf '  --age-key FILE  sops-nix host age key to install (default: detected on mounted media, or asked)\n'
  printf '  --sb-keys DIR   Secure Boot keys to install, an sbctl directory backup (holds keys/ & GUID)\n'
  printf '  HOST            Host of the flake to install (default: asked)\n'
  printf 'Paths asked interactively complete with Tab.\n'
}

flake=""
cache=""
host=""
agekeysrc=""
sbkeysrc=""
while [ $# -gt 0 ]; do
  case "$1" in
  --flake | --cache | --age-key | --sb-keys)
    [ $# -ge 2 ] || {
      usage >&2
      exit 2
    }
    case "$1" in
    --flake) flake="$2" ;;
    --cache) cache="$2" ;;
    --age-key) agekeysrc=$(realpath "$2") ;;
    --sb-keys) sbkeysrc=$(realpath "$2") ;;
    esac
    shift 2
    ;;
  -h | --help)
    usage
    exit 0
    ;;
  -*)
    usage >&2
    exit 2
    ;;
  *)
    [ -z "$host" ] || {
      usage >&2
      exit 2
    }
    host="$1"
    shift
    ;;
  esac
done

if [ "$(id -u)" -ne 0 ]; then
  set --
  [ -z "$flake" ] || set -- --flake "$flake"
  [ -z "$cache" ] || set -- "$@" --cache "$cache"
  [ -z "$agekeysrc" ] || set -- "$@" --age-key "$agekeysrc"
  [ -z "$sbkeysrc" ] || set -- "$@" --sb-keys "$sbkeysrc"
  [ -z "$host" ] || set -- "$@" "$host"
  exec sudo "$0" "$@"
fi

readme="${INSTALL_README:-${flake:-/etc/nix-flake}/README.md}"
if [ -t 1 ]; then
  bold=$(printf '\033[1m') blue=$(printf '\033[34m') yellow=$(printf '\033[33m')
  red=$(printf '\033[31m') green=$(printf '\033[32m') reset=$(printf '\033[0m')
else
  bold="" blue="" yellow="" red="" green="" reset=""
fi

say() { printf '%s==>%s %s\n' "$blue" "$reset" "$*"; }
ok() { printf '%s✓%s %s\n' "$green" "$reset" "$*"; }
warn() { printf '%s!! %s%s\n' "$yellow" "$*" "$reset" >&2; }
die() {
  printf '%sxx %s%s\n' "$red" "$*" "$reset" >&2
  exit 1
}

# ask QUESTION [DEFAULT]: read an answer from the terminal into $reply (DEFAULT when empty)
reply=""
ask() {
  if [ -n "${2:-}" ]; then
    printf '%s?%s %s [%s]: ' "$bold" "$reset" "$1" "$2"
  else
    printf '%s?%s %s: ' "$bold" "$reset" "$1"
  fi
  IFS= read -r reply </dev/tty || die "No terminal input, aborting"
  [ -n "$reply" ] || reply="${2:-}"
}

# ask_path QUESTION: read a path into $reply, completed with Tab when run by bash (as cfg is), ~ expanded
ask_path() {
  if [ -n "${BASH_VERSION:-}" ]; then
    # shellcheck disable=SC3045 # Readline (-e) only under bash, guarded above
    IFS= read -e -r -p "? $1: " reply </dev/tty || die "No terminal input, aborting"
  else
    printf '%s?%s %s: ' "$bold" "$reset" "$1"
    IFS= read -r reply </dev/tty || die "No terminal input, aborting"
  fi
  case "$reply" in
  \~ | \~/*) reply="$HOME${reply#\~}" ;;
  esac
}

# confirm QUESTION y|n: yes/no question, succeeds on yes
confirm() {
  while :; do
    if [ "$2" = y ]; then ask "$1 (Y/n)"; else ask "$1 (y/N)"; fi
    case "${reply:-$2}" in
    y | Y | yes | o | O | oui) return 0 ;;
    n | N | no | non) return 1 ;;
    esac
  done
}

# step TITLE y|s: print a step header, succeeds when the step must run
step() {
  printf '\n%s━━━ %s ━━━%s\n' "$bold" "$1" "$reset"
  while :; do
    ask "Run this step? y(es), s(kip), q(uit)" "$2"
    case "$reply" in
    y | Y | yes | o | O | oui) return 0 ;;
    s | S | skip | n | N | no | non) return 1 ;;
    q | Q | quit) exit 0 ;;
    esac
  done
}

# choose PROMPT ITEM…: numbered menu, the chosen item goes into $reply
choose() {
  prompt="$1"
  shift
  [ $# -gt 0 ] || die "Nothing to choose from for: $prompt"
  i=1
  for item in "$@"; do
    printf '  %s%2d%s) %s\n' "$bold" "$i" "$reset" "$item"
    i=$((i + 1))
  done
  while :; do
    if [ $# -eq 1 ]; then ask "$prompt" 1; else ask "$prompt"; fi
    i=1
    for item in "$@"; do
      if [ "$reply" = "$i" ] || [ "$reply" = "$item" ]; then
        reply="$item"
        return 0
      fi
      i=$((i + 1))
    done
  done
}

# readme_section TITLE_PREFIX: print a "### TITLE_PREFIX…" section of the README (the full setup guide)
readme_section() {
  if [ -r "$readme" ]; then
    awk -v s="### $1" 'index($0, s) == 1 { p = 1 } p && /^##/ && index($0, s) != 1 { p = 0 } p' "$readme"
  else
    warn "README not found ($readme), see https://github.com/gfauredev/nixos-config#nixos-setup-instructions"
  fi
}

online() { curl -fsS --connect-timeout 5 --max-time 10 -o /dev/null https://cache.nixos.org/nix-cache-info; }

# Offline caches (nix-cache-export directories) on mounted removable media
find_caches() {
  { find /run/media /media -maxdepth 5 -name systems -type f 2>/dev/null || true; } | while IFS= read -r f; do
    [ -f "${f%/systems}/nix-cache-info" ] && printf '%s\n' "${f%/systems}"
  done
  return 0
}

# Small files on mounted removable media containing PATTERN (skipping binary caches’ contents)
find_media_files() {
  { find /run/media /media -maxdepth 6 \( -name nar -o -name '*.narinfo' \) -prune -o \
    -type f -size -16k \( -name '*.txt' -o -name '*key*' \) -print 2>/dev/null || true; } |
    while IFS= read -r f; do grep -qs "$1" "$f" && printf '%s\n' "$f"; done
  return 0
}

# sbctl directory backups (holding keys/db/db.key) on mounted removable media
find_media_sbkeys() {
  { find /run/media /media -maxdepth 7 -type f -path '*/keys/db/db.key' 2>/dev/null || true; } |
    while IFS= read -r f; do printf '%s\n' "${f%/keys/db/db.key}"; done
  return 0
}

# choose_path PROMPT TYPE_LABEL CANDIDATES OTHER…: menu of newline-separated CANDIDATES, a typed path & OTHER choices
choose_path() {
  prompt="$1" label="$2" candidates="$3"
  shift 3
  oldifs="$IFS"
  IFS='
'
  # shellcheck disable=SC2086 # One candidate per line
  set -- $candidates "$label" "$@"
  IFS="$oldifs"
  choose "$prompt" "$@"
  if [ "$reply" = "$label" ]; then ask_path "$label"; fi
}

# with_cache COMMAND…: run a nix command preferring the offline cache (then the network if any), building
# what neither has, e.g. paths whose NAR file is missing from the cache
with_cache() {
  if [ -n "$cache" ]; then
    "$@" --option substituters "file://$cache?priority=10 https://cache.nixos.org" --option fallback true
  else
    "$@"
  fi
}

# The file defining the host in the flake or its inputs (a private flake extending a public one)
host_file() {
  if [ -e "$flake/system/$host.nix" ]; then
    printf '%s\n' "$flake/system/$host.nix"
    return 0
  fi
  with_cache nix eval --impure --raw --expr "
    let
      f = builtins.getFlake \"$flake\";
      # Skip package sets: big to fetch, never holding hosts
      names = builtins.filter (n: builtins.match \".*pkgs.*\" n == null) (builtins.attrNames f.inputs);
      find = l: if l == [ ] then \"\" else
        let p = \"\${f.inputs.\${builtins.head l}}/system/$host.nix\"; in
        if builtins.pathExists p then p else find (builtins.tail l);
    in find names" 2>/dev/null || true
}

# Erase the LUKS keyslots of every volume on DISK: disko only wipes signatures (wipefs), the old volume and its data
# stay recoverable, and disko reuses any LUKS header it still detects instead of formatting a new one
erase_luks() {
  disk=$(readlink -f "$1")
  lsblk -lnpo NAME,FSTYPE "$disk" | while read -r dev fstype; do
    [ "$fstype" = crypto_LUKS ] || continue
    for holder in /sys/class/block/"${dev##*/}"/holders/*; do
      [ -e "$holder/dm/name" ] || continue
      swapoff -a 2>/dev/null || true
      umount -R /mnt 2>/dev/null || true
      cryptsetup close "$(cat "$holder/dm/name")"
    done
    say "Erasing the LUKS keyslots of $dev (old data unrecoverable)"
    cryptsetup erase -q "$dev"
  done
}

# Run an interactive shell in the current terminal, its failure (last command’s status) is not ours
subshell() {
  printf '%sExit the shell (Ctrl-D or exit) to come back to the installation.%s\n' "$bold" "$reset"
  if command -v nu >/dev/null; then nu </dev/tty || true; else sh </dev/tty || true; fi
}

printf '%sGuided NixOS installation%s\n' "$bold" "$reset"
printf 'Each step asks before doing anything, the full guide is the README (%s).\n' "$readme"

# ─── _0._ Network or offline cache ───────────────────────────────────────────────────────────────────────────────────
printf '\n%s━━━ _0._ Network or offline cache ━━━%s\n' "$bold" "$reset"
if [ -z "$cache" ]; then
  found=$(find_caches)
  if [ -n "$found" ]; then
    say "Offline cache(s) found:"
    printf '  %s\n' "$found"
    # shellcheck disable=SC2086 # One cache directory per line, mount points without whitespace
    if confirm "Install offline from a prebuilt cache instead of the network?" n; then
      oldifs="$IFS"
      IFS='
'
      set -- $found
      IFS="$oldifs"
      choose "Offline cache" "$@"
      cache="$reply"
    fi
  fi
fi
while [ -z "$cache" ] && ! online; do
  warn "No network access (cache.nixos.org unreachable) and no offline cache chosen"
  choose "How to proceed" "Connect to a network (nmtui)" "Mount a USB disk (offline cache)" \
    "Type an offline cache path" "Retry" "Quit"
  case "$reply" in
  Connect*) nmtui </dev/tty || true ;;
  Mount*)
    mount.usb </dev/tty || true
    found=$(find_caches)
    [ -z "$found" ] || say "Offline cache(s) found: $(printf '%s ' "$found")"
    ;;
  Type*)
    ask_path "Offline cache directory (contains nix-cache-info & systems)"
    cache="$reply"
    ;;
  Quit) exit 0 ;;
  esac
done
if [ -n "$cache" ]; then
  cache=$(realpath "$cache")
  [ -f "$cache/systems" ] && [ -f "$cache/nix-cache-info" ] || die "$cache is not a nix-cache-export directory"
  say "Checking the cache integrity"
  missing=$(find "$cache" -maxdepth 1 -name '*.narinfo' -exec awk '/^URL: / { print $2 }' {} + |
    while IFS= read -r nar; do [ -e "$cache/$nar" ] || echo "$nar"; done | wc -l)
  if [ "$missing" -gt 0 ]; then
    warn "$missing NAR files missing from the cache (pruned while shared by an older nix-cache-export, or partial copy)"
    printf 'Rerun nix-cache-export (without --prune is enough) on this cache from the dev shell: it repairs it.\n'
    printf 'Otherwise, the installation builds what is missing from the flake (cache preferred, network if any).\n'
    confirm "Continue anyway?" y || exit 1
  fi
  # The flake exported with the cache: its inputs are all in the cache, unlike those of another revision (e.g. the
  # ISO's), whose git inputs (a public flake extended by a private one) would have to be cloned
  if [ -z "$flake" ] && [ -s "$cache/flake" ]; then
    if nix copy --from "file://$cache" "$(cat "$cache/flake")"; then
      flake=$(cat "$cache/flake")
    else
      warn "Can’t copy the flake exported with the cache, falling back to /etc/nix-flake"
    fi
  fi
  flake="${flake:-/etc/nix-flake}"
  ok "Offline installation from $cache (signatures checked against offlineCache.publicKeys), flake $flake"
else
  flake="${flake:-/etc/nix-flake}"
  ok "Online installation, building from $flake"
fi

# ─── Host ────────────────────────────────────────────────────────────────────────────────────────────────────────────
printf '\n%s━━━ Host to install ━━━%s\n' "$bold" "$reset"
if [ -z "$host" ]; then
  if [ -n "$cache" ]; then
    hosts=$(awk '{ print $1 }' "$cache/systems")
  else
    say "Evaluating the hosts of $flake"
    hosts=$(nix eval --json "$flake#nixosConfigurations" --apply 'cs: builtins.attrNames (removeAttrs cs [ "live" ])' |
      jq -r '.[]')
  fi
  # shellcheck disable=SC2086 # Host names have no whitespace
  choose "Host" $hosts
  host="$reply"
fi
case "$host" in
"" | *[!A-Za-z0-9_-]*) die "Invalid host name: $host" ;;
esac

# Host facts: TOPLEVEL (offline only) DISKO script (or "-" when installed by hand) DEVICE PERSIST AGEKEY ("-": none)
if [ -n "$cache" ]; then
  facts=$(awk -v h="$host" '$1 == h { print $2, $3, ($4 == "" ? "-" : $4), ($5 == "" ? "-" : $5), ($6 == "" ? "-" : $6) }' \
    "$cache/systems")
  [ -n "$facts" ] || die "Host $host not in $cache/systems"
else
  say "Evaluating $host"
  facts=$(nix eval --json "$flake#nixosConfigurations.$host" --apply '
    c: let f = c.config.filesystem; in {
      disko = if f.disko.enable then "build" else "-";
      device = c.config.disko.devices.disk.main.device or "-";
      persist = if f.impermanence.enable then f.impermanence.persistPath else "-";
      ageKey = c.config.sops.age.keyFile or "-";
    }' | jq -r '"- \(.disko) \(.device) \(.persist) \(.ageKey // "-")"')
fi
read -r toplevel disko device persist agekey <<EOF
$facts
EOF
[ "$persist" != - ] || persist=""
etc="/mnt$persist/etc/nixos" # Installation artifacts kept on the target (persistent with root impermanence)
summary="disko on $device"
[ "$disko" != - ] || summary="partitioned by hand"
[ -z "$persist" ] || summary="$summary, root impermanence ($persist)"
[ "$agekey" = - ] || summary="$summary, sops-nix ($agekey)"
ok "Host $host: $summary"

# ─── _1._ Secure Boot readiness ──────────────────────────────────────────────────────────────────────────────────────
printf '\n%s━━━ _1._ Secure Boot readiness ━━━%s\n' "$bold" "$reset"
if [ ! -d /sys/firmware/efi ]; then
  warn "Not booted in UEFI mode: Lanzaboote (Secure Boot) cannot install a bootloader"
  confirm "Continue anyway?" n || exit 1
elif sbctl status 2>/dev/null | grep -qi 'setup mode:.*enabled'; then
  ok "Firmware in Setup Mode, Secure Boot keys can be enrolled after the first boot"
else
  sbctl status || true
  warn "Firmware not in Setup Mode: custom Secure Boot keys can’t be enrolled after installation"
  readme_section "_1._"
  confirm "Continue (reset the firmware to Setup Mode later)?" y || exit 1
fi

# ─── _2._ Partition, encrypt, format disks ───────────────────────────────────────────────────────────────────────────
default=y
if mountpoint -q /mnt; then
  warn "/mnt is already mounted:"
  findmnt -R /mnt || true
  default=s
fi
if step "_2._ Partition, encrypt, format disks" "$default"; then
  if [ "$disko" != - ] && [ "$device" != - ]; then
    while [ ! -e "$device" ]; do
      warn "Target disk $device not found, disks present:"
      lsblk -do NAME,MODEL,SERIAL,TRAN,SIZE || true
      printf 'Set filesystem.disk = { model = "…"; serial = "…"; } (or device = "/dev/disk/by-id/…")\n'
      printf 'for %s in the (private) flake, then rebuild the cache or pass --flake.\n' "$host"
      choose "How to proceed" "Retry" "Partition by hand instead" "Quit"
      case "$reply" in
      Partition*)
        disko=-
        break
        ;;
      Quit) exit 0 ;;
      esac
    done
  fi
  if [ "$disko" != - ]; then
    if [ "$device" = - ]; then
      warn "Target disk unknown (cache exported by an older nix-cache-export), the one disko targets is wiped:"
      lsblk -do NAME,MODEL,SERIAL,TRAN,SIZE || true
    else
      lsblk -o NAME,SIZE,TYPE,FSTYPE,LABEL,MOUNTPOINTS "$device"
      printf '%sThe disko script WIPES %s (%s) entirely.%s\n' "$red" "$device" "$(readlink -f "$device")" "$reset"
    fi
    printf 'It prints a random LUKS recovery key (store it safely: it unlocks the disk until TPM2 enrollment),\n'
    printf 'then mounts everything on /mnt.\n'
    ask "Type the host name ($host) to wipe this disk"
    [ "$reply" = "$host" ] || die "Aborted, nothing was written"
    [ "$device" = - ] || erase_luks "$device"
    if [ "$disko" = build ]; then
      say "Building the disko script of $host"
      disko=$(nix build --no-link --print-out-paths "$flake#nixosConfigurations.$host.config.system.build.diskoScript")
    else
      say "Copying the disko script of $host from the offline cache"
      nix copy --from "file://$cache" "$disko"
    fi
    "$disko" </dev/tty
  else
    readme_section "_2._"
    say "Partition, encrypt, format, create subvolumes and mount them on /mnt (and /mnt/boot) in this shell"
    while :; do
      subshell
      mountpoint -q /mnt && mountpoint -q /mnt/boot && break
      warn "/mnt and /mnt/boot must be mounted"
      confirm "Go back to the shell?" y || break
    done
  fi
fi
mountpoint -q /mnt || die "Nothing mounted on /mnt, rerun the partitioning step"
mountpoint -q /mnt/boot || warn "Nothing mounted on /mnt/boot (ESP)"
[ -z "$persist" ] || mountpoint -q "/mnt$persist" || warn "/mnt$persist (impermanence) is not mounted"
ok "Target mounted on /mnt"

# ─── _3._ Other hardware configuration ───────────────────────────────────────────────────────────────────────────────
default=y
[ ! -e "$etc/hardware-configuration.nix" ] || default=s
if step "_3._ Hardware configuration (generate & compare)" "$default"; then
  install -d -m 0755 "$etc"
  nixos-generate-config --root /mnt --show-hardware-config >"$etc/hardware-configuration.nix"
  ok "Generated $etc/hardware-configuration.nix"
  [ "$disko" != - ] || lsblk -o NAME,SIZE,UUID,LABEL # Hand-installed hosts set their partitions UUIDs
  if confirm "Compare it with the hardware configuration of $host (system/$host.nix) in Helix?" y; then
    say "Looking for system/$host.nix in $flake and its inputs"
    hostfile=$(host_file)
    if [ -n "$hostfile" ]; then
      printf 'Side by side: generated (left), %s (right). Ctrl-w w switches, :qa quits.\n' "$hostfile"
      hx --vsplit "$etc/hardware-configuration.nix" "$hostfile" </dev/tty || true
    else
      warn "system/$host.nix not found in $flake nor its inputs, opening the generated configuration only"
      hx "$etc/hardware-configuration.nix" </dev/tty || true
    fi
  fi
  printf 'Report needed differences into the flake (another machine or --flake on a writable clone).\n'
fi

# ─── _4._ Keys & installation ────────────────────────────────────────────────────────────────────────────────────────
sbdir="/mnt$persist/var/lib/sbctl"
default=y
[ ! -d "$sbdir/keys" ] || default=s
if step "_4._ Secure Boot keys (Lanzaboote signs during nixos-install)" "$default"; then
  if [ -z "$sbkeysrc" ] && [ -d /var/lib/sbctl/keys ]; then
    ok "Reusing the Secure Boot keys of this live session (/var/lib/sbctl)"
  else
    if [ -z "$sbkeysrc" ]; then
      choose_path "Secure Boot keys" "Other sbctl directory backup (holds keys/ & GUID)" "$(find_media_sbkeys)" \
        "Create new keys"
      [ "$reply" = "Create new keys" ] || sbkeysrc="$reply"
    fi
    if [ -n "$sbkeysrc" ]; then
      [ -d "$sbkeysrc/keys" ] || die "$sbkeysrc/keys not found"
      install -d -m 0755 /var/lib/sbctl
      cp -a "$sbkeysrc/." /var/lib/sbctl/
    else
      sbctl create-keys
    fi
  fi
  install -d -m 0755 "/mnt$persist/var/lib"
  cp -a /var/lib/sbctl "/mnt$persist/var/lib/"
  ok "Keys copied to $sbdir"
  warn "Back up $sbdir safely: it signs every later rebuild"
fi

if [ "$agekey" != - ]; then
  target="/mnt$agekey"
  default=y
  [ ! -e "$target" ] || default=s
  if step "_4._ sops-nix host age key (decrypts user passwords)" "$default"; then
    install -d -m 0700 "$(dirname "$target")"
    if [ -z "$agekeysrc" ]; then
      say "Looking for age keys on mounted media"
      choose_path "Host age key" "Other key file (AGE-SECRET-KEY-…)" "$(find_media_files '^AGE-SECRET-KEY-')" \
        "Generate a new key"
      [ "$reply" = "Generate a new key" ] || agekeysrc="$reply"
    fi
    if [ -n "$agekeysrc" ]; then
      grep -qs '^AGE-SECRET-KEY-' "$agekeysrc" || die "No age secret key in $agekeysrc"
      install -m 0600 "$agekeysrc" "$target"
      printf 'Public key (must be a recipient of the secrets): %s\n' "$(age-keygen -y "$target")"
    else
      (umask 077 && age-keygen -o "$target")
      warn "Secrets must be re-encrypted for this host public key before installing (README, sops-nix):"
      age-keygen -y "$target"
      printf 'Add it to .sops.yaml, run "sops updatekeys secret/secret.yaml", then use that flake (--flake).\n'
      confirm "Continue anyway (user passwords won’t decrypt until then)?" n || exit 1
    fi
    ok "Host age key at $target"
  fi
fi

if step "_4._ Install NixOS ($host)" y; then
  [ -d "$sbdir/keys" ] || warn "No Secure Boot keys in $sbdir: Lanzaboote will fail to sign the bootloader"
  if [ -n "$cache" ] && say "Copying the prebuilt system from the offline cache" &&
    nix copy --from "file://$cache" --to /mnt "$toplevel"; then
    nixos-install -v --root /mnt --no-root-passwd --system "$toplevel"
  elif [ -n "$cache" ]; then
    warn "The prebuilt system can’t be copied entirely from the offline cache"
    printf 'Building %s from %s instead: the cache and paths already copied are used first, then the\n' "$host" "$flake"
    printf 'network if connected (only for what is missing), the rest is built locally.\n'
    confirm "Build it?" y || exit 1
    with_cache nixos-install -v --root /mnt --no-root-passwd --flake "$flake#$host"
  else
    nixos-install -v --root /mnt --no-root-passwd --flake "$flake#$host"
  fi
  ok "NixOS installed"
fi

# ─── Homes ───────────────────────────────────────────────────────────────────────────────────────────────────────────
if [ -n "$cache" ]; then
  homes=$(awk -v h="@$host" 'substr($1, length($1) - length(h) + 1) == h { print $1 }' "$cache/homes" 2>/dev/null || true)
else
  homes=$(nix eval --json "$flake#homeConfigurations" --apply builtins.attrNames 2>/dev/null |
    jq -r --arg h "@$host" '.[] | select(endswith($h))' || true)
fi
activations=""
if [ -n "$homes" ] && step "_4._ Install Home Manager homes (activated at first boot, before any login)" y; then
  for home in $homes; do
    confirm "Home $home?" y || continue
    hm=""
    if [ -n "$cache" ]; then
      hm=$(awk -v h="$home" '$1 == h { print $2 }' "$cache/homes")
      nix copy --from "file://$cache" --to /mnt "$hm" || {
        warn "Home $home can’t be copied entirely from the offline cache, building it from $flake"
        hm=""
      }
    fi
    if [ -z "$hm" ]; then # Built straight into the target store, not this live system’s RAM
      hm=$(with_cache nix build --no-link --print-out-paths --store /mnt --extra-substituters 'auto?trusted=1' \
        "$flake#homeConfigurations.\"$home\".activationPackage")
    fi
    install -d /mnt/nix/var/nix/gcroots
    ln -sfn "$hm" "/mnt/nix/var/nix/gcroots/home-manager-${home%@*}" # Survives garbage collection until activated
    activations="$activations${home%@*}: $hm/activate
"
    ok "Home $home copied"
  done
fi

# ─── After installation ──────────────────────────────────────────────────────────────────────────────────────────────
printf '\n%s━━━ Next steps, after reboot ━━━%s\n' "$bold" "$reset"
notes="$etc/install-notes.md"
install -d -m 0755 "$etc"
{
  printf '# %s installation (%s)\n\n' "$host" "$(date -Iseconds)"
  if [ -n "$activations" ]; then
    printf '## Homes\n\nActivated at first boot by home-manager-first-activation.service (before any login),\n'
    printf 'check with "systemctl status home-manager-first-activation". If it failed, run as each user:\n\n%s\n' \
      "$activations"
  fi
  readme_section "_5._"
  readme_section "_6._"
} >"$notes"
cat "$notes"
ok "These notes are kept on the target as ${notes#/mnt}"

choose "Finish" "Unmount /mnt and reboot" "Open a shell in the installed system (nixos-enter)" "Quit (stay in live)"
case "$reply" in
Unmount*)
  swapoff -a 2>/dev/null || true
  umount -R /mnt
  reboot
  ;;
Open*) nixos-enter --root /mnt </dev/tty ;;
esac
