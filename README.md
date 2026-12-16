---
lang: en
---

> <https://github.com/gfauredev/nixos-config.git>\
> <ssh://git@github.com:gfauredev/nixos-config.git>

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
- [Documentation and learning resources](#documentation-and-learning-resources)

<!--toc:end-->

**[NixOS]** allows me to have a system perfectly tailored to my needs and
expectations. I’m highly demanding on ergonomics, so I use a lot of tools that
make interacting with the computer more efficient and comfortable. Having to use
the mouse is a chore, so I live mostly in the terminal and in keyboard-driven
apps. I also hate when choices are made for me, things like default (bloat)
software or common configuration, and **[NixOS]** allows me to configure my
system at the very level of detail I want.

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
complemented with [Waybar](https://github.com/Alexays/Waybar), also considering
[eww](https://github.com/elkowar/eww).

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

Its `cfg` command performs a non-interactive installation for a disko-configured
host of this flake (embedded at `/etc/nix-flake`): run `cfg` with no arguments
to list available hosts and usage
(`cfg [--cache DIR] [--age-key FILE] HOST [FLAKE]`).

1. Verifies that the host’s configured disko target disk matches the machine
2. Wipes and formats it with disko
3. Generates `hardware-configuration.nix`
4. Creates Secure Boot keys, installs the given `--age-key` (or generates a new
   one)
5. Runs `nixos-install`
6. Installs all Home Manager homes for first-boot activation
7. Saves post-install notes in `/etc/nixos/install-notes.md`
   (`/persist/etc/nixos/` with root impermanence)
8. Unmounts `/mnt`

To install without any network, also export a signed binary cache of every
system (and its disko script), every home, and the flake with all its inputs
with `nix-cache-export` (in the dev shell).

> Before that, a cache signing key must be created, kept safely, and its public
> key added to `offlineCache.publicKeys` (in `system/default.nix` or the private
> flake)

```sh
nix key generate-secret --key-name offline-cache-1 # WARN To keep secretly (password manager…)
echo $KEY | nix key convert-secret-to-public # Into offlineCache.publicKeys
echo $KEY | nix-cache-export --key - --prune /run/media/$USER/DISK/nix-cache ../private
```

> Rerunning it only adds new store paths (`--prune` drops unused ones), and
> repairs paths whose NAR file is missing. Pass it to the installer with
> `cfg --cache DIR HOST`.

The cache holds the whole private configuration (secrets stay SOPS-encrypted),
so it must be treated with the same treat model.

On a [Ventoy] stick, it can be kept on a separate partition (Ventoy’s “Preserve
some space” install option formatted in exFAT).

### _1._ Boot, prepare Secure Boot setup

Before booting the installer, consider booting to the UEFI Setup if further
Secure Boot is wanted. If so, remove existing keys (Reset to Setup, Erase all
Settings…), and make sure Secure Boot is enabled.

Then, boot the installer image. With the offline cache, mount it and point
`CACHE` at it, e.g. `CACHE=/run/media/nixos/DISK/nix-cache`.

### _2._ Partition, encrypt, format disks

By default, (`filesystem.disko.enable`), disk configuration is declarative: GPT
with an ESP and a LUKS2 partition holding the Btrfs subvolumes `root`, `home`,
`nix`, `log`, `swap` (with swapfile) and `persist`.

Target disk is set in the private configuration with exact model name and serial
number (got from `lsblk -do NAME,MODEL,SERIAL,TRAN` or `ls -l /dev/disk/by-id`).

```nix
filesystem.disk = { model = "WD_BLACK SN850X 2000GB"; serial = "23123A800123"; }; # Or device = "/dev/disk/by-id/…";
```

Then host’s disko script can be run, **wiping entire disk without
confirmation**. It is completely non-interactive: when a TPM2 chip is present, a
throwaway random key formats LUKS2, enrolls a TPM2-only slot (no PIN, no PCR
binding yet so first boot and Secure Boot enrollment unlock unattended), and
wipes the throwaway slot; otherwise it formats with dummy passphrase
`"password"` to replace after boot. In either case, run `tpm-reenroll` from the
booted system in [_6._](#6-unlock-the-disk-with-tpm2) to enroll a recovery key,
harden TPM2 to PCR 7+15, optionally add a PIN (`--pin`/`--no-pin`), and remove
any dummy password.

```sh
DISKO=$(nix build --no-link --print-out-paths '/etc/nix-flake#nixosConfigurations.HOST.config.system.build.diskoScript')
# Offline: DISKO=$(awk '$1 == "HOST" { print $3 }' "$CACHE/systems"); sudo nix copy --from "file://$CACHE" "$DISKO"
sudo "$DISKO"
```

Hosts installed by hand (`filesystem.disko.enable = false`) follow the steps
below instead, and set `filesystem.{espDevice,luksDevice,cryptrootDevice}`.

Partition and label disks with `fdisk /dev/…` or `cfdisk /dev/…` with at least
one EFI System Partition (ESP) about 500 MB and one for (encrypted) root.

Setup encryption, like `cryptsetup luksFormat /dev/…` if the chosen file system
doesn’t support its own encryption. Use `cryptsetup open /dev/… cryptroot` to
open (decrypt) it.

Format the partitions, like `mkfs.fat -F 32 -n ESP /dev/…` for the `/boot` one,
or `mkfs.btrfs --label ROOT --compress zstd:1 --subvol root …` for the root.

Consider creating and mounting **subvolumes** (`root`, `persist` for root
impermanence, `nix` store, `home` users, `log` `/var/log`, `swap` `/swap`) with
file system specific commands.

> Root impermanence is opt-in per host with
> `filesystem.impermanence.enable = true;`. When enabled, on boot,
> `system/module/impermanence.nix` archives the previous `root` subvolume under
> `old_roots/` (pruned after 30 days) and creates a fresh `root` while keeping
> `/home` and opt-in `/persist` state intact.

Create a Btrfs swapfile

```sh
sudo btrfs filesystem mkswapfile --size 16448M --uuid clear /swap/swapfile
sudo swapon /swap/swapfile
```

> Hibernation resumes through systemd's `HibernateLocation` EFI variable, so
> `resume=` or `resume_offset=` kernel parameters should not be needed.

### _3._ Other hardware configuration

Run the command `nixos-generate-config --root /mnt --dir .` to create a hardware
config in the working directory. Then, compare with chosen system hardware
configuration and fix it if needed.

For hosts installed by hand, set partitions UUIDs after obtaining them with
`lsblk -o NAME,SIZE,UUID,LABEL`.

### _4._ Install from the Nix flake

Every host imports Lanzaboote, which signs the bootloader and kernels with the
keys under `/var/lib/sbctl` **during** `nixos-install`.

Create the Secure Boot keys first, in the target root (also needed for every
later rebuild, to keep safely).

```sh
sudo sbctl create-keys
sudo install -d -m 0755 /mnt/var/lib # /mnt/persist/var/lib with root impermanence
sudo cp -a /var/lib/sbctl /mnt/var/lib/ # /mnt/persist/var/lib/ with root impermanence
```

With the private flake, also place the host `age` key at
`/mnt/var/lib/sops-nix/key.txt` (`/mnt/persist/var/lib/sops-nix/key.txt` with
root impermanence), and re-encrypt the secrets for its public key (see below)
before installing.

Use the command `nixos-install -v --root /mnt --flake '/etc/nix-flake#HOST'` to
install the `HOST` specific NixOS System from this flake. Offline, install the
prebuilt system from the cache instead (signatures checked against
`offlineCache.publicKeys`):

```sh
SYSTEM=$(awk '$1 == "HOST" { print $2 }' "$CACHE/systems")
sudo nix copy --from "file://$CACHE" --to /mnt "$SYSTEM"
sudo nixos-install -v --root /mnt --system "$SYSTEM"
```

Then user home(s) can be installed in the target store, and are activated at the
first boot, before any login, by `home-manager-first-activation.service` (`cfg`
does it for every home of the host):

```sh
HM=$(nix build --no-link --print-out-paths --store /mnt '/etc/nix-flake#homeConfigurations."USER@HOST".activationPackage')
# Offline: HM=$(awk '$1 == "USER@HOST" { print $2 }' "$CACHE/homes"); sudo nix copy --from "file://$CACHE" --to /mnt "$HM"
sudo ln -s "$HM" /mnt/nix/var/nix/gcroots/home-manager-USER # Picked up at first boot, then removed
```

The system can be updated with my custom helper tool located at
`home/module/shell/script/configure.sh` and mapped to the command `cfg` (`cfg h`
to display usage).

### _5._ Set up Secure Boot

Boot the installed system, then check that everything is signed, and the
firmware is ready for Secure Boot enforcement with `sudo sbctl verify` and
`sudo sbctl status` (Setup Mode must be enabled, see
[_1._ Boot, prepare Secure Boot setup](#1-boot-prepare-secure-boot-setup)).

Finally, enforce Secure Boot with `sudo sbctl enroll-keys --microsoft`, then
reboot (and definitively enable Secure Boot in UEFI if needed). Keeping
Microsoft’s keys lets the firmware still load option ROMs (GPU, Thunderbolt…)
signed by Microsoft, whose absence can brick some machines. Proper Secure Boot
enablement can be checked with `bootctl status`.

> `fwupd-efi-sign.service` allow firmware updates (`fwupdmgr update`) to keep
> working with custom keys by signing UEFI capsule loader with the Secure Boot
> `db` key at each boot, check with `systemctl status fwupd-efi-sign`.

### _6._ Unlock the disk with TPM2

Once Secure Boot is enforced, harden the LUKS2 volume with `tpm-reenroll` (pass
`--pin` to require a PIN, or `--no-pin` to stay TPM2-only; defaults to PIN on
PCs and no PIN on servers). On a freshly installed disko host, it unlocks
automatically (via the initial PCR-less TPM2 slot or dummy `"password"`),
enrolls a recovery key first (store it safely in your password manager), binds
TPM2 to PCR 7 (Secure Boot state and keys) + PCR 15 = 0 (no volume unlocked yet
this boot), and removes any dummy `"password"` slot. The policy survives kernel
and NixOS updates, as Lanzaboote signs them with the same key.

When the TPM refuses (firmware or `dbx` update, Secure Boot keys reset or
toggled, TPM cleared, or too many wrong PINs), the initrd falls back to the
passphrase prompt: unlock with the recovery key and rerun `tpm-reenroll`.

After `tpm-reenroll`, disko hosts keep only the recovery key and TPM2 slots.
Hosts installed by hand (or without TPM2) can replace their passphrase with a
long random recovery key, typed the same on any keyboard layout:

```sh
DEV=/dev/disk/by-partlabel/disk-main-luks # Or filesystem.luksDevice: see `tpm-reenroll --help`
sudo systemd-cryptenroll "$DEV" --recovery-key # Store it in the password manager
sudo cryptsetup open --test-passphrase "$DEV" # Type the stored recovery key: must succeed
sudo systemd-cryptenroll "$DEV" --wipe-slot=password # Unlock with the recovery key
sudo systemd-cryptenroll "$DEV" # Lists the remaining slots: tpm2 & recovery
sudo cryptsetup luksHeaderBackup "$DEV" --header-backup-file luks-header.img # Keep it offline
```

Servers (`system/module/server.nix`) default to TPM2 without PIN, to reboot
unattended. They can be unlocked remotely through the initrd SSH server
(`boot.initrd.network.ssh` in the private configuration) with
`ssh -p 2222 root@HOST` then `systemd-tty-ask-password-agent`. After that, rerun
`tpm-reenroll`.

## Other configuration repositories

Some other Git repositories constituting configuration elements.

- My Nix flake (development)
  [environment templates](https://github.com/gfauredev/dev-templates)
  - Submoduled [in this repository](./dev-templates/)
  - Used with the command `dev <stack>` (defined in `home/module/shell`)
- My [Typst library](https://gitlab.com/gfauredev/typst-lib)
  - Submoduled [in this repository](./home/module/typst/)
  - Symlinked at `$XDG_DATA_HOME/typst/packages/local`

I use a flake in a private repository for private configuration. It takes this
(public) flake as input and extends it where private configuration is needed, as
in the example `private/`.

User passwords are stored encrypted with
[sops-nix](https://github.com/Mic92/sops-nix), which must be set up:

```sh
# Generate a root-only host age key and print its public key
KEYDIR=/var/lib/sops-nix # /persist/var/lib/sops-nix with root impermanence
sudo install -d -m 0700 -o root -g root "$KEYDIR"
sudo age-keygen -o "$KEYDIR/key.txt"
sudo chmod 0600 "$KEYDIR/key.txt"
sudo age-keygen -y "$KEYDIR/key.txt" # Copy this as host key
```

```sh
# Generate an admin age key and print its public key
KEYDIR=~/.config/sops/age
age-keygen -o "$KEYDIR/key.txt"
chmod 0600 "$KEYDIR/key.txt"
age-keygen -y "$KEYDIR/key.txt" # Copy this as admin key
```

```yml
# Put admin + host public keys in private/.sops.yaml
keys:
  - &admin age admin key
  - &host age host key

creation_rules:
  - path_regex: secret/secret\.yaml$
    key_groups:
      - age:
          - *admin
          - *host
```

```sh
# Then secrets can be edited with
sops private/secret/secret.yaml
# For example, put this output under user-password: {user: }
mkpasswd -m yescrypt
```

## Documentation and learning resources

- [NixOS documentation](https://nixos.org/manual/nixos/unstable)
- [Home Manager documentation](https://nix-community.github.io/home-manager)
- [Home Manager options](https://nix-community.github.io/home-manager/options.html)
- [The Nix Way Dev Templates](https://github.com/the-nix-way/dev-templates)
- [NixOS options](https://search.nixos.org/options)
- [NixOS packages](https://search.nixos.org/packages)
- [NixOS Wiki](https://nixos.wiki)
- [Nix.dev](https://nix.dev)
- [Vimjoyer YouTube channel](https://www.youtube.com/@vimjoyer)
- [MyNixOS search engine](https://mynixos.com/search)
- [Noogle search engine](https://noogle.dev)
- [Global Nix options search engine](https://searchix.alanpearce.eu/all/search)
- [NixOS and flakes](https://nixos-and-flakes.thiscute.world/nixos-with-flakes/nixos-flake-configuration-explained)
  - <https://nixos-and-flakes.thiscute.world/other-usage-of-flakes>
- [NixOS starter flake configs](https://github.com/Misterio77/nix-starter-configs)
  - <https://github.com/Misterio77/nix-config/blob/main/flake.nix>
- [Hlissner’s config](https://github.com/hlissner/dotfiles)
- [Gvolpe’s flake article](https://gvolpe.com/blog/private-flake)
  - <https://github.com/gvolpe/nix-config/blob/master/flake.nix>
- [Yelite’s cfg article](https://greenfield.blog/posts/private-nix-flake-with-public-subtree)
- [Mitchellh’s config](https://github.com/mitchellh/nixos-config)
- <https://determinate.systems/posts/extending-nixos-configurations>

[Config]: https://github.com/gfauredev/nixos-config
[Repository]: https://github.com/gfauredev/nixos-config
[Mirror]: https://gitlab.com/gfauredev/nixos-config
[Nix]: https://nixos.org
[NixOS]: https://nixos.org
[Ventoy]: https://www.ventoy.net
