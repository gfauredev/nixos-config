---
lang: en
---

# My NixOS flake systems and homes configurations

<!--toc:start-->

- [Conventions of this repository](#conventions-of-this-repository)
- [NixOS’ setup instructions](#nixos-setup-instructions)
  - [_0._ Build the installer image](#0-build-the-installer-image)
  - [_1._ Boot, prepare Secure Boot setup](#1-boot-prepare-secure-boot-setup)
  - [_2._ Partition, encrypt, format disks](#2-partition-encrypt-format-disks)
  - [_3._ Other hardware configuration](#3-other-hardware-configuration)
  - [_4._ Install from the Nix flake](#4-install-from-the-nix-flake)
  - [_5._ Set up Secure Boot](#5-set-up-secure-boot)
  - [_6._ Unlock the disk with TPM2](#6-unlock-the-disk-with-tpm2)
- [Other configuration repositories](#other-configuration-repositories)
- [GitHub to GitLab push mirroring](#github-to-gitlab-push-mirroring)
- [Documentation and learning resources](#documentation-and-learning-resources)

<!--toc:end-->

**NixOS** allows me to have a system perfectly tailored to my needs and
expectations. I’m highly demanding on ergonomics, so I use a lot of tools that
make interacting with the computer more efficient and comfortable. Having to use
the mouse is a chore, so I live mostly in the terminal and in keyboard-driven
apps. I also hate when choices are made for me, things like default (bloat)
software or common configuration, and **NixOS** allows me to configure my system
at the very level of detail I want.

First, I use the [bépo](https://bepo.fr) ergonomic **keyboard layout**, which is
optimized for writing French, as well as English and code. There are other
optimized layouts worth considering, such as [Ergopti](https://ergopti.fr) or
[Optimot](https://optimot.fr).

Added to that, the amazing [kanata](https://github.com/jtroo/kanata)
kernel-level key remapping daemon (replacing
[keyd](https://github.com/rvaiya/keyd)), that allows me to define system-wide
Helix/Vim-like motions, layers, and tap-hold chords.

[Hyprland](https://hyprland.org) dynamic Wayland **window manager**, to
efficiently organize apps on monitors and workspace with the keyboard,
complemented with **Waybar** (also considering **Eww**).

Physically, my keyboard looks like…
[![Framework Laptop 13 keyboard](griffin-physical-keymap.png)](https://keyboard-layout-editor.com/#/gists/afaa8480eeb1b7cec95a0fbd7199ebd8)
…but this config has its bunch of remappings… TODO add keymaps with remaps.

[Nushell](https://www.nushell.sh) **interactive shell**, modern, working with
structured data, allowing sophisticated pipelines on them. I use it along a lot
of other tools that make terminal life easier.

- [broot](https://dystroy.org/broot) fast and ergonomic file fuzzy-finder.
- [zoxide](https://github.com/ajeetdsouza/zoxide) smarter, faster cd
  alternative.
- [bat](https://github.com/sharkdp/bat) to display text files neatly.
- [atuin](https://atuin.sh) cross-terminal and cross-devices command history.
- [ripgrep](https://github.com/BurntSushi/ripgrep) with
  [ripgrep-all](https://github.com/phiresky/ripgrep-all) to quickly search
  full-text inside any file.
- [fd](https://github.com/sharkdp/fd) to quickly find files.
- [sd](https://github.com/chmln/sd) to easily replace a pattern in one or a
  batch of files.
- [bottom](https://github.com/ClementTsang/bottom) to monitor system resources
  with neat plots.
- …

Additionally, I use [Dash shell](http://gondor.apana.org.au/~herbert/dash) as my
**login shell** and default scripts runner (`/bin/sh`), because it’s very fast,
strictly POSIX compliant and by such has a reduced attack surface.

[Helix](https://helix-editor.com) is my go-to **text editor** which is
terminal-based, featureful, modern and most importantly modal, allowing to edit
text very efficiently. It has strong LSP support, interesting productivity
features such as global pickers, and growing DAP and plugins support.

My main **terminal** emulator is [Ghostty](https://ghostty.org) which is modern,
quick and feature-complete, with [foot](https://codeberg.org/dnkl/foot) as a
lightweight native Wayland fallback.

Vicinae is my general **launcher** with which I launch apps, web searches, do
calculations, quickly copy passwords, search for emojis…

I’m considering CLI tools such as
[himalaya](https://github.com/pimalaya/himalaya) and
[khal](https://github.com/pimutils/khal) for **personal information
management**.

[Stylix](https://stylix.danth.me) flake to enforce my favorite color theme, my
favorite fonts and other style settings everywhere. To fully leverage OLED
screens for power saving, I always set background to pitch black `#000000`.

- [Catppuccin Mocha](https://catppuccin.com) colorscheme, with black background.
- [Libertinus Serif]() Serif font, for paragraphs…
- [Inter]() Sans font, for UI, titles, slides…
- [JetBrainsMono]() `Nerd Font` Mono font, for code, terminal…
- [Noto Color Emoji]() for emoticons.
- [Bibata Modern Ice]() cursor theme.

<!-- - [Libre Baskerville]() Serif font, for paragraphs… -->
<!-- - [FiraCode]() `Nerd Font` Mono font, for code, terminal… -->

Nix flake’s dev shells to manage all my development environments declaratively,
and [direnv](https://direnv.net) allows activating them effortlessly with my
`dev` command (defined in `home/module/shell`).

## Conventions of this repository

- Files and directories names are `kebab-case` and singular
- `system` contains (NixOS) configurations related to specific devices (hosts)
  - Systems are named after a mythological entity
  - The `module` subdirectory contains Nix modules
- `home` contains (Home-Manager) configurations related to users’ homes
  - Users usernames are their initials
  - The `module` subdirectory contains Nix modules

## NixOS’ setup instructions

### _0._ Build the installer image

Build a custom live NixOS ISO image from this flake with `nix build` (default).

Boot it from a bootable USB stick (I recommend a multi-ISO one, using a tool
like [Ventoy]).

It should contain a `cfg` installation helper script that among other niceties
brings you to this current flake embedded at `/etc/nix-flake`.

To install without any network, also export a signed binary cache of every
system (and its disko script), every home, and the flake with all its inputs,
from a machine that builds them (`nix-cache-export` is in the dev shell). The
secret signing key lets anyone holding it push software to your hosts: generate
it once and keep it only in the password manager. Its public key goes in
`offlineCache.publicKeys` (in `system/default.nix` or the private flake) before
building the ISO, so that the live system and installed hosts trust it:

```sh
nix key generate-secret --key-name offline-cache-1 | pass insert -m nix/offline-cache
pass show nix/offline-cache | nix key convert-secret-to-public # Into offlineCache.publicKeys
pass show nix/offline-cache | nix-cache-export --key - --prune /run/media/$USER/DISK/nix-cache ../private
```

Re-running it only adds new store paths (`--prune` drops unused ones). It holds
the whole private configuration (secrets stay SOPS-encrypted): keep the disk as
secured as the ISO. On a [Ventoy] stick, put it on a separate partition (keep
space with Ventoy’s “Preserve some space” install option, format it ext4, Btrfs
or exFAT, not FAT32 and its 4 GiB file limit): Ventoy keeps its own data
partition busy while the ISO runs, unless `"VTOY_LINUX_REMOUNT": "1"` is set in
the control plugin of `ventoy/ventoy.json`.

### _1._ Boot, prepare Secure Boot setup

Before booting the installer, consider booting to the UEFI Setup if further
Secure Boot is wanted. If so, remove existing keys (Reset to Setup, Erase all
Settings…), and make sure Secure Boot is enabled.

Then, boot the installer image. With the offline cache, mount it and point
`CACHE` at it, e.g. `CACHE=/run/media/nixos/DISK/nix-cache`.

### _2._ Partition, encrypt, format disks

Hosts with `filesystem.disko.enable` (default) declare their disk in
`system/module/filesystem.nix`: GPT with an ESP and a LUKS2 partition (labels
`disk-main-ESP`, `disk-main-luks`) holding the Btrfs subvolumes `root`, `home`,
`nix`, `log`, `swap` (with its swapfile) and `persist`. Set the target disk in
the private configuration, from `lsblk -do NAME,MODEL,SERIAL,TRAN` (or
`ls -l /dev/disk/by-id`), never as a `/dev/sdX` or `/dev/nvmeXnY` name:

```nix
filesystem.disk = { model = "WD_BLACK SN850X 2000GB"; serial = "23123A800123"; }; # Or device = "/dev/disk/by-id/…";
```

Then run the host’s disko script: it **wipes that disk without confirmation**,
asks the LUKS passphrase, prints a random recovery key (store it in the password
manager, see [_6._](#6-unlock-the-disk-with-tpm2)), and mounts everything on
`/mnt`:

```sh
DISKO=$(nix build --no-link --print-out-paths '/etc/nix-flake#nixosConfigurations.HOST.config.system.build.diskoScript')
# Offline: DISKO=$(awk '$1 == "HOST" { print $3 }' "$CACHE/systems"); sudo nix copy --from "file://$CACHE" "$DISKO"
sudo "$DISKO"
```

Hosts installed by hand (`filesystem.disko.enable = false`) follow the steps
below instead, and set `filesystem.{espDevice,luksDevice,cryptrootDevice}`.

Partition the disks (and label them), like `fdisk /dev/…` or `cfdisk /dev/…`
with at least one EFI System Partition (ESP) about 1 GB and one for (encrypted)
root.

Setup encryption, like `cryptsetup luksFormat /dev/…` if the chosen file system
doesn’t support its own encryption. Use `cryptsetup open /dev/… cryptroot` to
open (decrypt) it.

Format the partitions, like `mkfs.fat -F 32 -n ESP /dev/…` for the `/boot` one,
or `mkfs.btrfs --label ROOT --compress zstd:1 --subvol root …` for the root.

Consider creating and mounting **subvolumes** (`root`, `persist` for root
impermanence, `nix` store, `home` users, `log` `/var/log`, `swap` `/swap`…) with
file system specific commands. Root impermanence is opt-in per host with
`filesystem.impermanence.enable = true;`. When enabled, on boot,
`system/module/impermanence.nix` archives the previous `root` subvolume under
`old_roots/` (pruned after 30 days) and creates a fresh `root` while keeping
`/home` and opt-in `/persist` state intact. For a Btrfs swapfile (hibernation
resumes through systemd's `HibernateLocation` EFI variable, so no `resume=` or
`resume_offset=` kernel parameters are needed), create it with:

```sh
sudo btrfs filesystem mkswapfile --size 16448M --uuid clear /swap/swapfile
sudo swapon /swap/swapfile
```

### _3._ Other hardware configuration

Run the command `nixos-generate-config --root /mnt --dir .` to create a hardware
config in the working directory. Then, compare with chosen system hardware
configuration and fix it if needed.

For hosts installed by hand, set partitions UUIDs after obtaining them with
`lsblk -o NAME,SIZE,UUID,LABEL`.

### _4._ Install from the Nix flake

Every host already imports `system/module/secureboot.nix` (Lanzaboote), which
signs the boot loader and kernels with the keys under `/var/lib/sbctl`
**during** `nixos-install`: without them, the installation fails at the boot
loader step. So create the Secure Boot keys first, in the target root (they are
also needed for every later rebuild, so never lose them):

```sh
sudo sbctl create-keys
sudo install -d -m 0755 /mnt/var/lib # /mnt/persist/var/lib with root impermanence
sudo cp -a /var/lib/sbctl /mnt/var/lib/ # /mnt/persist/var/lib/ with root impermanence
```

With the private flake, also place the host `age` key at
`/mnt/var/lib/sops-nix/key.txt` (`/mnt/persist/var/lib/sops-nix/key.txt` with
root impermanence), and re-encrypt the secrets for its public key (see below)
before installing: otherwise users get no password on first boot.

Use the command `nixos-install -v --root /mnt --flake '/etc/nix-flake#HOST'` to
install the `HOST` specific NixOS System from this flake. Offline, install the
prebuilt system from the cache instead (signatures checked against
`offlineCache.publicKeys`):

```sh
SYSTEM=$(awk '$1 == "HOST" { print $2 }' "$CACHE/systems")
sudo nix copy --from "file://$CACHE" --to /mnt "$SYSTEM"
sudo nixos-install -v --root /mnt --system "$SYSTEM"
```

Then user home(s) can be installed with
`home-manager switch --flake /etc/nix-flake#USER@HOST`, or offline, after the
first boot, as `USER` with the cache mounted:

```sh
HM=$(awk '$1 == "USER@HOST" { print $2 }' "$CACHE/homes")
nix copy --from "file://$CACHE" "$HM" && "$HM/activate"
```

The system can be updated with my custom helper tool located at
`home/module/shell/script/configure.sh` and mapped to the command `cfg` (`cfg h`
to display usage).

### _5._ Set up Secure Boot

Boot the installed system, then check that everything is signed and the firmware
is ready for Secure Boot enforcement with `sudo sbctl verify` and
`sudo sbctl status` (Setup Mode must be enabled, see
[_1._ Boot, prepare Secure Boot setup](#1-boot-prepare-secure-boot-setup)).

Finally, enforce Secure Boot with `sudo sbctl enroll-keys --microsoft`, then
reboot (and definitively enable Secure Boot in UEFI if needed). Keeping
Microsoft’s keys lets the firmware still load option ROMs (GPU, Thunderbolt…)
signed by Microsoft, whose absence can brick some machines. You can now check if
Secure Boot is properly enabled with `bootctl status`.

Firmware updates (`fwupdmgr update`) keep working: `fwupd-efi-sign.service`
signs fwupd’s UEFI capsule loader with the Secure Boot `db` key at each boot
(check with `systemctl status fwupd-efi-sign`).

### _6._ Unlock the disk with TPM2

Once Secure Boot is enforced, bind the LUKS2 volume to the TPM2 with
`tpm-reenroll`: it asks the passphrase (or recovery key), then a PIN (none on
servers, see below). The policy (PCR 7, the Secure Boot state and keys, and PCR
15 still blank, so it only unseals before any volume was unlocked) survives
kernel and NixOS updates, as Lanzaboote signs them with the same key.

When the TPM refuses (firmware or `dbx` update, Secure Boot keys reset or
toggled, TPM cleared, or too many wrong PINs: dictionary-attack lockout), the
initrd falls back to the passphrase prompt: unlock with the recovery key, then
run `tpm-reenroll` again.

Replace the human passphrase with a long random recovery key, typed the same on
any keyboard layout (disko already enrolled one, skip its first command):

```sh
DEV=/dev/disk/by-partlabel/disk-main-luks # Or filesystem.luksDevice: see `tpm-reenroll --help`
sudo systemd-cryptenroll "$DEV" --recovery-key # Store it in the password manager
sudo cryptsetup open --test-passphrase "$DEV" # Type the stored recovery key: must succeed
sudo systemd-cryptenroll "$DEV" --wipe-slot=password # Unlock with the recovery key
sudo systemd-cryptenroll "$DEV" # Lists the remaining slots: tpm2 & recovery
sudo cryptsetup luksHeaderBackup "$DEV" --header-backup-file luks-header.img # Keep it offline
```

Servers (`system/module/server.nix`) default to TPM2 without PIN, to reboot
unattended: this protects disks taken out (theft, disposal, RMA), not a stolen
whole machine. When the TPM refuses, unlock remotely through the initrd SSH
server (`boot.initrd.network.ssh` in the private configuration) with
`ssh -p 2222 root@HOST` then `systemd-tty-ask-password-agent`, enter the
recovery key, and run `tpm-reenroll` once booted.

## Other configuration repositories

Some other git repositories constitute configuration elements, but are not
directly included in this flake:

- My Nix flake (development)
  [environment templates](https://github.com/gfauredev/dev-templates)
  - Submoduled [in this repository](./dev-templates/)
  - Used with the command `dev <stack>` (defined in `home/module/shell`)
- My [Typst library](https://gitlab.com/gfauredev/typst-lib)
  - Submoduled [in this repository](./home/module/typst/)
  - Symlinked at `$XDG_DATA_HOME/typst/packages/local`

Additionally, I use a flake in a private repository for private configuration.
It takes this (public) flake as input and extends it where private configuration
is needed, as in the example `private/`. User passwords are stored encrypted
with [sops-nix](https://github.com/Mic92/sops-nix) (`private/system/sops.nix`,
`private/.sops.yaml`, `private/secret/secret.yaml`) using
`neededForUsers = true` and a host `age` key stored at
`/var/lib/sops-nix/key.txt`, or `/persist/var/lib/sops-nix/key.txt` on hosts
with root impermanence (mounted in initrd, so impermanent roots can decrypt
passwords before user creation):

```sh
# 1. On each target host, generate a root-only host age key and print its public key:
KEYDIR=/var/lib/sops-nix # /persist/var/lib/sops-nix with root impermanence
sudo install -d -m 0700 -o root -g root "$KEYDIR"
sudo age-keygen -o "$KEYDIR/key.txt"
sudo chmod 0600 "$KEYDIR/key.txt"
sudo age-keygen -y "$KEYDIR/key.txt"

# 2. Put your admin + host public keys in private/.sops.yaml, hash a password, and edit secrets:
mkpasswd -m yescrypt
sops private/secret/secret.yaml
```

## GitHub to GitLab push mirroring

1. **Create the target repository on GitLab** (e.g.
   `https://gitlab.com/gfauredev/nixos-config`, initialized empty with no
   README).
2. **Create a GitLab access token** (least-privilege recommendation: a **Project
   Access Token** under the GitLab project’s _Settings → Access Tokens_):
   - **Role:** `Maintainer` (required to force-push / update protected branches
     such as `main`, or `Developer` if branch protection allows it)
   - **Scopes:** `write_repository`
   - _(Alternatively, use a Personal Access Token with the `write_repository`
     scope if mirroring to a personal namespace where project tokens are
     unavailable.)_
3. **Allow force pushes on protected branches (GitLab):** under the GitLab
   project’s _Settings → Repository → Protected branches_, enable **Allowed to
   force push** on `main` (and any protected tags/branches) so history rewrites
   or branch pruning from GitHub never get rejected.
4. **Configure GitHub Actions credentials:** in this GitHub repository’s
   _Settings → Secrets and variables → Actions_:
   - Under **Repository secrets**, create `GITLAB_TOKEN` containing the GitLab
     token from step 2. (The workflow passes it via a temporary `GIT_ASKPASS`
     helper with username `oauth2` so the token never appears in URLs, logs, or
     `.git/config`.)
   - _(Optional)_ Under **Repository variables**, override `GITLAB_REPO`
     (default: `${{ github.repository }}`, i.e. `gfauredev/nixos-config`) or
     `GITLAB_HOST` (default: `gitlab.com`) if the GitLab mirror uses a different
     path or self-hosted instance.
5. **Verify & rotate:** trigger **Actions → Mirror to GitLab → Run workflow**
   once to verify the initial sync, and set a reminder to rotate `GITLAB_TOKEN`
   before its GitLab expiration date.

## Documentation and learning resources

- [NixOS documentation](https://nixos.org/manual/nixos/unstable)
- [Home Manager documentation](https://nix-community.github.io/home-manager)
- [Home Manager options](https://nix-community.github.io/home-manager/options.html)
- [The Nix Way Dev Templates](https://github.com/the-nix-way/dev-templates)
- [NixOS Wiki](https://nixos.wiki)
- [Nix.dev](https://nix.dev)
- [Vimjoyer YouTube channel](https://www.youtube.com/@vimjoyer)
- [Global Nix options search engine](https://searchix.alanpearce.eu/all/search)
- [NixOS and flakes](https://nixos-and-flakes.thiscute.world/nixos-with-flakes/nixos-flake-configuration-explained)
- [NixOS starter flake configs](https://github.com/Misterio77/nix-starter-configs)
- [Hlissner’s config](https://github.com/hlissner/dotfiles)
- [Gvolpe’s flake article](https://gvolpe.com/blog/private-flake)
- [Yelite’s cfg article](https://greenfield.blog/posts/private-nix-flake-with-public-subtree)
- [Mitchellh’s config](https://github.com/mitchellh/nixos-config)

[Nix]: https://nixos.org
[Ventoy]: https://www.ventoy.net
