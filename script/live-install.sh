#!/bin/sh
# Non-interactive NixOS installation from the live ISO (its `cfg` command):
# verifies that the host's disko disk config matches this machine, that the system evaluates (or is fully cached)
# and that at least one account will be able to log in (decrypting sops-nix passwords with the given age key),
# then partitions/encrypts/formats with disko (TPM2-only without PIN when a TPM2 is present, else dummy
# "password"), generates hardware-configuration.nix, installs Secure Boot and sops-nix keys, runs nixos-install,
# installs Home Manager homes for first-boot activation, copies /etc/nix-flake to the target, and unmounts /mnt.
set -eu

default_flake="/etc/nix-flake"

list_hosts() {
  hosts=""
  if [ -e "$default_flake/flake.nix" ]; then
    hosts=$(nix eval --offline --json "$default_flake#nixosConfigurations" \
      --apply 'cs: builtins.attrNames (removeAttrs cs [ "live" ])' 2>/dev/null | jq -r '.[]' 2>/dev/null || true)
  fi
  if [ -z "$hosts" ] && [ -n "${INSTALL_HOSTS:-}" ]; then
    hosts=$(printf '%s\n' "$INSTALL_HOSTS" | tr ' ' '\n')
  fi
  if [ -n "$hosts" ]; then
    printf '%s\n' "$hosts"
  else
    printf '(none detected — pass a FLAKE path or --cache DIR)\n'
  fi
}

usage() {
  printf 'Usage: cfg [--cache DIR] [--age-key FILE] HOST [FLAKE]\n\n'
  printf 'Non-interactive NixOS installer for disko-configured hosts.\n\n'
  printf 'Arguments:\n'
  printf '  HOST            Host of the flake to install\n'
  printf '  FLAKE           Flake to install from (default: flake exported with --cache, else %s)\n\n' "$default_flake"
  printf 'Options:\n'
  printf '  --cache DIR     Offline binary cache from nix-cache-export (else uses network)\n'
  printf '  --age-key FILE  sops-nix host age secret key to install (needed to decrypt sops-nix secrets, such as\n'
  printf '                  passwords: the install is refused before touching the disk if no account could log in)\n'
  printf '  -h, --help      Show this help and available hosts\n\n'
  printf 'Available hosts:\n'
  list_hosts | sed 's/^/  /'
}

if [ $# -eq 0 ]; then
  usage
  exit 0
fi

host=""
flake=""
cache=""
agekeysrc=""
while [ $# -gt 0 ]; do
  case "$1" in
  --cache | --age-key)
    [ $# -ge 2 ] || {
      usage >&2
      exit 2
    }
    case "$1" in
    --cache) cache=$(realpath -m "$2") ;;
    --age-key) agekeysrc=$(realpath -m "$2") ;;
    esac
    shift 2
    ;;
  -h | --help)
    usage
    exit 0
    ;;
  -*)
    printf 'Unknown option: %s\n\n' "$1" >&2
    usage >&2
    exit 2
    ;;
  *)
    if [ -z "$host" ]; then
      host="$1"
    elif [ -z "$flake" ]; then
      flake="$1"
    else
      printf 'Unexpected argument: %s\n\n' "$1" >&2
      usage >&2
      exit 2
    fi
    shift
    ;;
  esac
done

[ -n "$host" ] || {
  usage >&2
  exit 2
}
case "$host" in
*[!A-Za-z0-9_-]*)
  printf 'Invalid host name: %s\n' "$host" >&2
  exit 2
  ;;
esac

# Resolve local flake paths before sudo (which may change PWD/HOME), while leaving flake URIs untouched
if [ -n "$flake" ] && [ -e "$flake" ]; then
  flake=$(realpath "$flake")
fi

if [ "$(id -u)" -ne 0 ]; then
  set --
  [ -z "$cache" ] || set -- "$@" --cache "$cache"
  [ -z "$agekeysrc" ] || set -- "$@" --age-key "$agekeysrc"
  set -- "$@" "$host"
  [ -z "$flake" ] || set -- "$@" "$flake"
  exec sudo "$0" "$@"
fi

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

readme="${INSTALL_README:-${flake:-$default_flake}/README.md}"
readme_section() {
  if [ -r "$readme" ]; then
    awk -v s="### $1" 'index($0, s) == 1 { p = 1 } p && /^##/ && index($0, s) != 1 { p = 0 } p' "$readme"
  else
    warn "README not found ($readme), see https://github.com/gfauredev/nixos-config#set-up-instructions"
  fi
}

online() { curl -fsS --connect-timeout 5 --max-time 10 -o /dev/null https://cache.nixos.org/nix-cache-info; }

with_cache() {
  if [ -n "$cache" ]; then
    "$@" --option substituters "file://$cache?priority=10 https://cache.nixos.org" --option fallback true
  else
    "$@"
  fi
}

# Erase LUKS keyslots on DISK: disko only wipes signatures (wipefs), leaving old data recoverable
# and potentially letting disko reuse an old LUKS header instead of formatting fresh.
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
    say "Erasing existing LUKS keyslots on $dev"
    cryptsetup erase -q "$dev"
  done
}

# ─── Pre-flight checks (before touching the disk) ────────────────────────────────────────────────────────────────────
if [ -n "$agekeysrc" ]; then
  [ -r "$agekeysrc" ] || die "Cannot read age key file: $agekeysrc"
  grep -qs '^AGE-SECRET-KEY-' "$agekeysrc" || die "No AGE-SECRET-KEY found in $agekeysrc"
fi

if [ -n "$cache" ]; then
  if [ ! -f "$cache/systems" ] || [ ! -f "$cache/nix-cache-info" ]; then
    die "$cache is not a nix-cache-export directory (missing systems or nix-cache-info)"
  fi
  say "Checking offline cache integrity ($cache)"
  missing=$(find "$cache" -maxdepth 1 -name '*.narinfo' -exec awk '/^URL: / { print $2 }' {} + |
    while IFS= read -r nar; do [ -e "$cache/$nar" ] || echo "$nar"; done | wc -l)
  if [ "$missing" -gt 0 ]; then
    warn "$missing NAR files missing from $cache (missing paths will be fetched/built if possible)"
  fi
  if [ -z "$flake" ] && [ -s "$cache/flake" ]; then
    if nix copy --from "file://$cache" "$(cat "$cache/flake")"; then
      flake=$(cat "$cache/flake")
    else
      warn "Could not copy flake exported with cache, falling back to $default_flake"
    fi
  fi
  flake="${flake:-$default_flake}"
  ok "Offline installation from $cache (flake: $flake)"
else
  flake="${flake:-$default_flake}"
  online || die "No network access (cache.nixos.org unreachable). Connect to a network (e.g. nmtui) or pass --cache DIR."
  ok "Online installation (flake: $flake)"
fi

if [ ! -d /sys/firmware/efi ]; then
  die "Not booted in UEFI mode: Lanzaboote (Secure Boot) requires UEFI."
fi
if sbctl status 2>/dev/null | grep -qi 'setup mode:.*enabled'; then
  ok "UEFI firmware is in Setup Mode"
else
  warn "UEFI firmware is not in Setup Mode: reset Secure Boot keys to Setup Mode in UEFI before enrolling keys after first boot"
fi

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
# Host facts (system.build.installFacts, system/module/install-facts.nix), plus TOPLEVEL & DISKO paths offline
if [ -n "$cache" ]; then
  paths=$(awk -v h="$host" '$1 == h { print $2, $3 }' "$cache/systems")
  if [ -z "$paths" ]; then
    avail=$(awk '{ print "  " $1 }' "$cache/systems")
    die "$(printf 'Host "%s" not found in %s/systems. Available hosts:\n%s' "$host" "$cache" "$avail")"
  fi
  read -r toplevel disko <<EOF
$paths
EOF
  [ -s "$cache/facts/$host.json" ] ||
    die "$cache has no facts/$host.json (exported by an older nix-cache-export): export the cache again"
  cp "$cache/facts/$host.json" "$tmp/facts.json"
else
  say "Evaluating host $host from $flake"
  nix eval --json "$flake#nixosConfigurations.$host.config.system.build.installFacts" >"$tmp/facts.json" ||
    die "Host \"$host\" not found in $flake#nixosConfigurations (or its installFacts do not evaluate)"
  toplevel=- disko=-
  [ "$(jq -r .disko "$tmp/facts.json")" != true ] || disko=build
fi
fact() { jq -r "$1 // \"-\"" "$tmp/facts.json"; }
device=$(fact .device)
persist=$(fact .persist)
agekey=$(fact .ageKey)
luks_dev=$(fact .luksDevice)
[ "$persist" != - ] || persist=""
etc="/mnt$persist/etc/nixos"

# Verify disko configuration matches this machine's disk before making any changes
if [ "$disko" = - ]; then
  die "Host $host has disko disabled (filesystem.disko.enable = false); refusing non-interactive install. Partition and install manually (see README)."
fi
case "$device" in
"" | - | *UNSET*)
  lsblk -do NAME,MODEL,SERIAL,TRAN,SIZE >&2 || true
  die "Host $host has no disko target disk configured (device: $device). Set filesystem.disk = { model = \"…\"; serial = \"…\"; } (or device = \"/dev/disk/by-id/…\") in the flake."
  ;;
esac
if [ ! -b "$device" ]; then
  lsblk -do NAME,MODEL,SERIAL,TRAN,SIZE >&2 || true
  die "Target disk for host $host does not exist on this machine: $device (wrong host selected, or filesystem.disk does not match the installed drive)."
fi
if mountpoint -q /mnt; then
  die "/mnt is already mounted; unmount it first (sudo umount -R /mnt) before running cfg."
fi
ok "Host $host matches target disk $device ($(readlink -f "$device"))"

# Print the sops-nix secret FILE (FORMAT, sops --extract EXTRACT) decrypted with the --age-key only
sops_secret() {
  file="$1"
  case "$2" in
  yaml | json) set -- --input-type "$2" --extract "$3" ;;
  binary) set -- --input-type binary --output-type binary ;;
  *) set -- --input-type "$2" ;; # dotenv/ini: whole file, only proves that the key decrypts it
  esac
  # Never another key: no SOPS_AGE_* (but the file), no ~/.ssh/id_* nor GnuPG keyring of the live system (HOME)
  env -u SOPS_AGE_KEY -u SOPS_AGE_KEY_CMD -u SOPS_AGE_SSH_PRIVATE_KEY_FILE -u SOPS_AGE_SSH_PRIVATE_KEY_CMD \
    -u GNUPGHOME SOPS_AGE_KEY_FILE="$agekeysrc" HOME="$tmp" XDG_CONFIG_HOME="$tmp" sops decrypt "$@" "$file"
}

# Refuse to install a system nobody could log in to (mutableUsers = false: a password that can't be provisioned
# locks the account, root has none, laptops run no SSH server), from what the configuration and --age-key provide
say "Checking that at least one account will be able to log in"
able=""
blocked=""
undecryptable=""
for user in $(jq -r '.logins | keys[]' "$tmp/facts.json"); do
  login() { jq -r --arg u "$user" ".logins[\$u]$1 // \"-\"" "$tmp/facts.json"; }
  how=""
  why=""
  if [ "$(login .password)" = true ]; then
    how="password hash in the configuration"
  elif [ "$(login .sops)" != - ]; then
    file=$(login .sops.file)
    secret="$(login .sops.key) in ${file##*/}"
    if [ -z "$agekeysrc" ]; then
      why="password hash encrypted with sops ($secret) and no --age-key given"
    elif [ ! -r "$file" ]; then
      why="its sops file $file is missing from the store"
    elif ! value=$(sops_secret "$file" "$(login .sops.format)" "$(login .sops.extract)" 2>"$tmp/sops.err"); then
      why="--age-key cannot decrypt its password hash ($secret): $(head -n1 "$tmp/sops.err")"
      undecryptable="$undecryptable  $user: $why
"
    else
      case "$value" in
      "!"* | "*"*) why="its sops-encrypted password hash ($secret) is a locked one (! or *)" ;;
      *) how="password hash decrypted from $secret with --age-key" ;;
      esac
    fi
  elif [ "$(login .passwordFile)" != - ]; then
    why="hashedPasswordFile $(login .passwordFile) is not provisioned by sops-nix, so it can't be checked"
  else
    why="no password (hashedPassword, hashedPasswordFile, password… all unset)"
  fi
  if [ "$(login .ssh)" = true ]; then
    how="${how:+$how, }OpenSSH authorized keys"
  fi
  if [ -n "$how" ]; then
    able="$able  $user: $how
"
  else
    blocked="$blocked  $user: $why
"
  fi
done
if [ -n "$undecryptable" ]; then
  die "$(printf '%s cannot decrypt the sops-nix secrets of %s (wrong key, or not one of their recipients: add its public\nkey to .sops.yaml, run sops updatekeys and install from the updated flake):\n%s' \
    "$agekeysrc" "$host" "$undecryptable")"
fi
if [ -z "$able" ]; then
  die "$(printf 'No account of %s could log in once installed, refusing to touch the disk:\n%s\nSet a password hash in the configuration (users.users.<name>.hashedPassword), or encrypt one with sops\n(user-password/<name>, see README) and pass the host age key decrypting it with --age-key FILE.' \
    "$host" "$blocked")"
fi
printf '%s' "$able" | while IFS= read -r line; do ok "${line#  }"; done
[ -z "$blocked" ] || printf '%s' "$blocked" | while IFS= read -r line; do warn "${line#  } (locked)"; done
if [ "$agekey" != - ] && [ -z "$agekeysrc" ]; then
  warn "No --age-key given: sops-nix secrets of $host won't decrypt until its host age key is placed at $agekey"
elif [ "$agekey" = - ] && [ -n "$agekeysrc" ]; then
  warn "$host does not use sops-nix (secrets.sopsFile unset): --age-key $agekeysrc will not be installed"
fi

# The whole system must evaluate (assertions included) or be cached before the disk is wiped (~10 s)
if [ -z "$cache" ]; then
  say "Evaluating the whole $host system before touching the disk"
  nix eval --raw "$flake#nixosConfigurations.$host.config.system.build.toplevel.drvPath" >/dev/null ||
    die "System $host does not evaluate (see above): disk left untouched"
  ok "System $host evaluates"
elif ! nix path-info --store "file://$cache" --recursive "$toplevel" "$disko" >/dev/null 2>&1; then
  if online; then
    warn "Cache $cache lacks part of the $host system closure: missing paths will be downloaded or built"
  else
    die "Cache $cache lacks part of the $host system closure and there is no network: disk left untouched (export the cache again)"
  fi
fi

# ─── 1. Partition, encrypt, format & mount (disko) ───────────────────────────────────────────────────────────────────
printf '\n%s━━━ 1. Partition, encrypt & format (%s) ━━━%s\n' "$bold" "$device" "$reset"
erase_luks "$device"
if [ "$disko" = build ]; then
  say "Building disko script for $host"
  disko=$(nix build --no-link --print-out-paths "$flake#nixosConfigurations.$host.config.system.build.diskoScript")
else
  say "Copying disko script for $host from offline cache"
  nix copy --from "file://$cache" "$disko"
fi
"$disko"
mountpoint -q /mnt || die "Disko finished but /mnt is not mounted"
mountpoint -q /mnt/boot || die "Disko finished but /mnt/boot (ESP) is not mounted"
[ -z "$persist" ] || mountpoint -q "/mnt$persist" || die "Disko finished but /mnt$persist (impermanence) is not mounted"

luks_mode="dummy"
if [ -b "$luks_dev" ] && systemd-cryptenroll "$luks_dev" 2>/dev/null | awk '$2 == "tpm2" { f = 1 } END { exit !f }'; then
  luks_mode="tpm2"
  ok "Disk formatted and mounted on /mnt (LUKS2 unlocked by TPM2, no PIN yet)"
else
  warn "Disk formatted and mounted on /mnt (no TPM2: LUKS2 formatted with dummy passphrase \"password\")"
fi

# ─── 2. Hardware configuration ───────────────────────────────────────────────────────────────────────────────────────
printf '\n%s━━━ 2. Hardware configuration ━━━%s\n' "$bold" "$reset"
install -d -m 0755 "$etc"
nixos-generate-config --root /mnt --show-hardware-config >"$etc/hardware-configuration.nix"
ok "Saved $etc/hardware-configuration.nix"

# ─── 3. Secure Boot & sops-nix keys ──────────────────────────────────────────────────────────────────────────────────
printf '\n%s━━━ 3. Secure Boot & sops-nix keys ━━━%s\n' "$bold" "$reset"
sbdir="/mnt$persist/var/lib/sbctl"
if [ -d /var/lib/sbctl/keys ]; then
  ok "Reusing existing Secure Boot keys from /var/lib/sbctl"
else
  say "Creating Secure Boot keys"
  sbctl create-keys
fi
install -d -m 0755 "/mnt$persist/var/lib"
cp -a /var/lib/sbctl "/mnt$persist/var/lib/"
ok "Secure Boot keys copied to $sbdir (back this directory up safely)"

if [ "$agekey" != - ] && [ -n "$agekeysrc" ]; then
  target="/mnt$agekey"
  install -d -m 0700 "$(dirname "$target")"
  install -m 0600 "$agekeysrc" "$target"
  ok "Installed host age key at $target (public key: $(age-keygen -y "$target"))"
fi

# ─── 4. Install NixOS ────────────────────────────────────────────────────────────────────────────────────────────────
printf '\n%s━━━ 4. Install NixOS (%s) ━━━%s\n' "$bold" "$host" "$reset"
if [ -n "$cache" ] && say "Copying prebuilt system from offline cache" &&
  nix copy --from "file://$cache" --to /mnt "$toplevel"; then
  nixos-install -v --root /mnt --no-root-passwd --system "$toplevel"
elif [ -n "$cache" ]; then
  warn "Prebuilt system could not be copied entirely from cache; building from $flake with cache fallback"
  with_cache nixos-install -v --root /mnt --no-root-passwd --flake "$flake#$host"
else
  nixos-install -v --root /mnt --no-root-passwd --flake "$flake#$host"
fi
ok "NixOS installed"

# ─── 5. Home Manager homes ───────────────────────────────────────────────────────────────────────────────────────────
if [ -n "$cache" ]; then
  homes=$(awk -v h="@$host" 'substr($1, length($1) - length(h) + 1) == h { print $1 }' "$cache/homes" 2>/dev/null || true)
else
  homes=$(nix eval --json "$flake#homeConfigurations" --apply builtins.attrNames 2>/dev/null |
    jq -r --arg h "@$host" '.[] | select(endswith($h))' || true)
fi
activations=""
if [ -n "$homes" ]; then
  printf '\n%s━━━ 5. Install Home Manager homes ━━━%s\n' "$bold" "$reset"
  for home in $homes; do
    hm=""
    if [ -n "$cache" ]; then
      hm=$(awk -v h="$home" '$1 == h { print $2 }' "$cache/homes")
      nix copy --from "file://$cache" --to /mnt "$hm" || {
        warn "Home $home could not be copied from cache; building from $flake"
        hm=""
      }
    fi
    if [ -z "$hm" ]; then
      hm=$(with_cache nix build --no-link --print-out-paths --store /mnt --extra-substituters 'auto?trusted=1' \
        "$flake#homeConfigurations.\"$home\".activationPackage")
    fi
    install -d /mnt/nix/var/nix/gcroots
    ln -sfn "$hm" "/mnt/nix/var/nix/gcroots/home-manager-${home%@*}"
    activations="$activations${home%@*}: $hm/activate
"
    ok "Installed home $home (will activate at first boot)"
  done
fi

# ─── 6. Embedded flake ───────────────────────────────────────────────────────────────────────────────────────────────
if [ -d "$default_flake" ]; then
  printf '\n%s━━━ 6. Copy embedded flake (%s) ━━━%s\n' "$bold" "$default_flake" "$reset"
  flake_dst="/mnt$persist$default_flake"
  rm -rf "$flake_dst"
  install -d -m 0755 "$flake_dst"
  cp -a "$(readlink -f "$default_flake")/." "$flake_dst/"
  chown -R 0:0 "$flake_dst"
  chmod -R u+rwX,go+rX,go-w "$flake_dst"
  ok "Copied embedded flake to ${flake_dst#/mnt} (world-readable)"
else
  warn "Embedded flake $default_flake not found, skipping copy to target"
fi

# ─── 7. Next steps & unmount ─────────────────────────────────────────────────────────────────────────────────────────
printf '\n%s━━━ Next steps, after reboot ━━━%s\n' "$bold" "$reset"
printf '# %s installation (%s)\n\n' "$host" "$(date -Iseconds)"
printf '## Disk encryption\n\n'
if [ "$luks_mode" = tpm2 ]; then
  printf 'Root LUKS2 volume was enrolled with TPM2 only (no PIN, no PCR binding) so first boot and\n'
  printf 'Secure Boot key enrollment unlock unattended. Once Secure Boot is enforced, run:\n\n'
  printf '  tpm-reenroll           # enroll recovery key + PCR 7+15 (with PIN on PCs, no PIN on servers)\n'
  printf '  tpm-reenroll --pin     # require a PIN with TPM2\n'
  printf '  tpm-reenroll --no-pin  # keep TPM2-only without PIN, hardened to PCR 7+15\n\n'
else
  printf 'No TPM2 was detected at install time: root LUKS2 volume uses dummy passphrase "password".\n'
  printf 'After booting, replace it (or enroll TPM2 and wipe it with tpm-reenroll):\n\n'
  printf '  sudo cryptsetup luksChangeKey %s\n\n' "$luks_dev"
fi
if [ "$agekey" != - ] && [ -z "$agekeysrc" ]; then
  printf '## sops-nix host age key\n\nNo host age key was installed: sops-nix secrets do not decrypt until one is placed\n'
  printf 'at %s (root-only, 0600), whose public key is a recipient of the secrets (.sops.yaml).\n\n' "$agekey"
fi
if [ -n "$activations" ]; then
  printf '## Homes\n\nActivated at first boot by home-manager-first-activation.service (before any login),\n'
  printf 'check with "systemctl status home-manager-first-activation". If it failed, run as each user:\n\n%s\n' \
    "$activations"
fi
readme_section "_4._"
readme_section "_5._"

say "Unmounting /mnt"
swapoff -a 2>/dev/null || true
umount -R /mnt
cryptsetup close cryptroot 2>/dev/null || true
ok "Installation complete. Run 'reboot' to boot into $host."
