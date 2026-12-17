---
lang: en
---

> <https://github.com/gfauredev/nixos-config.git>\
> <ssh://git@github.com:gfauredev/nixos-config.git>

# My NixOS Flake Systems and Homes Configurations

<!--toc:start-->

- [Conventions of This Repository](#conventions-of-this-repository)
- [Set up Instructions](#set-up-instructions)
  - [_0._ Prepare the Installer](#0-prepare-the-installer)
    - [Export a Signed Nix Binary Cache of Every Flake Output](#export-a-signed-nix-binary-cache-of-every-flake-output)
  - [_1._ Boot, Prepare the Secure Boot Setup](#1-boot-prepare-the-secure-boot-setup)
  - [_2._ Partition, Encrypt, Format Disks](#2-partition-encrypt-format-disks)
  - [_3._ Install from the Nix Flake](#3-install-from-the-nix-flake)
  - [_4._ Set up Secure Boot](#4-set-up-secure-boot)
  - [_5._ Unlock the Disk with TPM2](#5-unlock-the-disk-with-tpm2)
- [Other Configuration Repositories](#other-configuration-repositories)
- [Documentation and Learning Resources](#documentation-and-learning-resources)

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
…but this configuration has its bunch of remaps… TODO add remaps layers.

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
terminal-based, featureful, modern and most importantly modal, allowing editing
text very efficiently. It has strong LSP support, interesting productivity
features such as global pickers, and growing DAP and plugins support.

My main **terminal** emulator is [Ghostty](https://ghostty.org) which is modern,
fast, and feature-complete, with [foot](https://codeberg.org/dnkl/foot) as a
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

- [Catppuccin Mocha](https://catppuccin.com) color scheme, with black background
- [Libertinus Serif](https://github.com/alerque/libertinus) Serif font, for
  paragraphs…
- [Inter](https://github.com/rsms/inter) Sans font, for UI, titles, slides…
- [JetBrainsMono](https://www.jetbrains.com/lp/mono) `Nerd Font` Mono font, for
  code, terminal…
- [Noto Color Emoji](https://fonts.google.com/noto/specimen/Noto+Color+Emoji)
  for emoticons
- [Bibata Modern Ice](https://github.com/ful1e5/Bibata_Cursor) cursor theme

Nix flake’s dev shells to manage all my development environments declaratively,
and [direnv](https://direnv.net) allows activating them effortlessly with my
`dev` command (defined in `home/module/shell`).

## Conventions of This Repository

- Files and directories names are `kebab-case` and singular
- `system` contains (NixOS) configurations related to specific devices (hosts)
  - Systems are named after a mythological entity
  - The `module` subdirectory contains Nix modules
- `home` contains (Home-Manager) configurations related to users’ homes
  - Users usernames are their initials
  - The `module` subdirectory contains Nix modules

## Set up Instructions

### _0._ Prepare the Installer

Build a custom live NixOS ISO image from this flake with `nix build` (default),
or download the [latest](https://github.com/gfauredev/nixos-config/releases) ISO
ready-made by the forge CI/CD.

Flash it onto a bootable device or copy it to a multi-image boot tool like a
[Ventoy] one.

Depending on what’s wanted, prepare a way to provide the running live installer
additional configuration elements, like a sibling `exFAT` partition, a `sshfs`
mount, another drive…

- Private configuration Nix flake: personal information and (encrypted) secrets
- SOPS Nix host keys: decrypt secrets in configuration
- On-disk complete Nix cache of these configurations: totally offline install
- SSH keys: pull private configuration repositories, remote installation…

Use the embedded `cfg [--cache DIR] [--age-key FILE] HOST [FLAKE]` command to
install `HOST`, provided it has `disko` disk(s) configured with name and serial
(WILL TOTALLY WIPE CONFIGURED DISKS WITHOUT CONFIRMATION). `cfg` autonomously:

1. Verifies that the host’s configured `disko` target disk matches the machine
2. Formats it according to `disko` layout, overwriting any existing partition(s)
3. Generates `hardware-configuration.nix` (for later reference)
4. Creates Secure Boot keys, installs the given `--age-key` (or generates a new)
5. Installs the NixOS system with `nixos-install`
6. Installs all Home Manager homes configured for first-boot activation
7. Saves post-install notes in `/etc/nixos/install-notes.md`
8. Unmounts `/mnt`

> By default, `cfg` installs this very flake embedded in ISO at `/etc/nix-flake`

#### Export a Signed Nix Binary Cache of Every Flake Output

> To install without any network

First, a cache signing key must be created (AND KEPT SAFELY), and its public key
added to configuration’s `offlineCache.publicKeys` for the ISO to trust it.

```sh
KEY=$(nix key generate-secret --key-name offline-cache-1) # WARN To keep secretly (password manager…)
echo $KEY | nix key convert-secret-to-public # TODO Paste into config’s offlineCache.publicKeys
```

Then it can be written (for example to a partition mounted in `~/usb/data`).

```sh
echo $KEY | nix-cache-export --key - --prune ~/usb/data/nix-cache
```

> Export is incremental and `--prune` drops unused derivations

The cache holds the whole private configuration (secrets stay SOPS-encrypted),
so it must be treated with the same treat model.

### _1._ Boot, Prepare the Secure Boot Setup

Before booting the installer, consider booting to the UEFI Setup if Secure Boot
is wanted (recommended). If so, remove existing keys (Reset to Setup, Erase all
Settings…) to land in Setup Mode, and make sure Secure Boot is enabled.

Then, boot the installer on the target system.

### _2._ Partition, Encrypt, Format Disks

By default disk configuration is declarative and performed automatically by
`disko`. Usually a GPT with an `ESP` and a `LUKS2` partition containing a Btrfs,
with sub volumes `root`, `home`, `nix`, `log`, `swap` (with a swap file) and
eventually `persist`.

Target disk is set in the private configuration with exact model name and serial
number (got from `lsblk -do NAME,MODEL,SERIAL,TRAN` or `ls -l /dev/disk/by-id`).

```nix
filesystem.disk = { model = "WD_BLACK SN850X 2000GB"; serial = "EXAMPLESERIAL"; };
```

To install host by hand `filesystem.disko.enable = false` follow the steps below
instead, and set `filesystem.{espDevice,luksDevice,cryptrootDevice}`.

Partition and label disks with `fdisk /dev/…` or `cfdisk /dev/…` with at least
one EFI System Partition (ESP) about 500 MB and one for (encrypted) root.

Set up encryption, like `cryptsetup luksFormat /dev/…` if the chosen filesystem
doesn’t support its own encryption. Use `cryptsetup open /dev/… cryptroot` to
open (decrypt) it.

Format the partitions, like `mkfs.fat -F 32 -n ESP /dev/…` for the `/boot` one,
or `mkfs.btrfs --label ROOT --compress zstd:1 --subvol root …` for the root.

Consider creating and mounting **sub volumes** (`root`, `persist` for root
impermanence, `nix` store, `home` users, `log` `/var/log`, `swap` `/swap`) with
file system specific commands.

Create a Btrfs swap file

```sh
sudo btrfs filesystem mkswapfile --size 16448M --uuid clear /swap/swapfile
sudo swapon /swap/swapfile
```

Configure the newly created partitions UUIDs (they can be obtained with
`lsblk -o NAME,SIZE,UUID,LABEL`).

### _3._ Install from the Nix Flake

Installer signs kernel and bootloader (for Secure Boot) during install, so
create keys first and place them in the target root (also needed for every later
rebuild, to keep safely).

```sh
sudo sbctl create-keys
sudo install -d -m 0755 /mnt/var/lib # /mnt/persist/var/lib with root impermanence
sudo cp -a /var/lib/sbctl /mnt/var/lib/ # /mnt/persist/var/lib/ with root impermanence
```

If there’s encrypted secrets, also place or generate a host `age` key at
`/mnt/var/lib/sops-nix/key.txt` (`/mnt/persist/var/lib/sops-nix/key.txt` with
root impermanence).

Use the command `nixos-install -v --root /mnt --flake '/etc/nix-flake#HOST'` to
install the `HOST` specific NixOS System from this flake.

To install offline, the prebuilt cache can be used.

```sh
SYSTEM=$(awk '$1 == "HOST" { print $2 }' "$CACHE/systems")
sudo nix copy --from "file://$CACHE" --to /mnt "$SYSTEM"
sudo nixos-install -v --root /mnt --system "$SYSTEM"
```

Then user home(s) can be installed in the target store, and are activated at the
first boot before any login (`home-manager-first-activation.service`).

```sh
HM=$(nix build --no-link --print-out-paths --store /mnt '/etc/nix-flake#homeConfigurations."USER@HOST".activationPackage')
# Offline: HM=$(awk '$1 == "USER@HOST" { print $2 }' "$CACHE/homes"); sudo nix copy --from "file://$CACHE" --to /mnt "$HM"
sudo ln -s "$HM" /mnt/nix/var/nix/gcroots/home-manager-USER # Picked up at first boot, then removed
```

The system can later be configured and updated with my custom
[`cfg`](./home/module/shell/script/configure.sh) helper tool (`cfg h` to display
usage).

### _4._ Set up Secure Boot

Boot the installed system, then check that the firmware is ready for Secure Boot
enforcement with `sudo sbctl verify` and `sudo sbctl status` (Setup Mode must be
enabled, see the [step _1._](#1-boot-prepare-the-secure-boot-setup)).

Finally, enforce Secure Boot with `sudo sbctl enroll-keys --microsoft`, then
reboot (and definitively enable Secure Boot in UEFI if needed).

> Keeping Microsoft’s keys lets the firmware still load option ROMs (GPU,
> Thunderbolt…) signed by Microsoft, whose absence can brick some machines.

Proper Secure Boot activation can be checked with `bootctl status`.

### _5._ Unlock the Disk with TPM2

> A freshly installed `disko` host unlocks automatically (via the initial
> PCR-less TPM2 slot or dummy `"password"`).

Once Secure Boot is enforced, harden the `LUKS2` volume with `tpm-reenroll`:

1. Enrolls a recovery key (store it safely in password manager)
2. Binds TPM2 to `PCR 7` (Secure Boot state and keys) + `PCR 15 = 0` (no volume
   unlocked yet this boot)
3. Removes any dummy `"password"` slot

If TPM refuses (firmware or `dbx` update, Secure Boot keys reset or toggled, TPM
cleared, or too many wrong PINs), the initrd falls back to the passphrase
prompt, it can be unlocked with the recovery key. After, rerun `tpm-reenroll`.

[Servers](`system/module/server.nix`) default to TPM2 without PIN, to reboot
unattended. They can be unlocked remotely through the initrd SSH server with
`ssh -p 2222 root@HOST` then `systemd-tty-ask-password-agent`. After, rerun
`tpm-reenroll`.

## Rebuild from the CI Binary Cache

[CI](./.github/workflows/ci.yml) builds every host system (`nixos-hosts` job)
and home (`home-hosts` job) on each push to `main`, and pushes them to the
`gfauredev` Cachix binary cache that hosts substitute from. `cfg ci s r` pushes
the public repository (if it has unpushed commits), then waits for
`Build nixos-hosts` to push the cache before rebuilding the system, and for
`Build home-hosts` before rebuilding the home, so the rebuilds download instead
of compiling. For example, `cfg u ci s r` updates inputs, lets CI build them,
then rebuilds.

Successful CI runs take 14 minutes on average and never less than 7
(`CFG_CI_MIN_DURATION`, in seconds), so `cfg` checks the job status only once
the run is 7 minutes old, then every minute (every 2 minutes without GitHub
authentication). A CI failure is therefore noticed at the earliest 7 minutes
after the run starts. `cfg` stops without rebuilding if the job fails or isn't
cached after 45 minutes (`CFG_CI_TIMEOUT`, in seconds). It rebuilds without waiting if no CI run
appears within 5 minutes (`CFG_CI_START_TIMEOUT`), as happens when only files
ignored by CI changed. It doesn't wait at all in `loc`/`offl` mode, off the
default branch, or if the repository's `origin` isn't on GitHub (set
`CFG_CI_REPO=owner/repo`). CI builds this public flake's configurations: what
only the private flake adds still builds locally, but it shares most of the
closure.

GitHub configuration needed:

- **Actions enabled** on the repository, with the `ci.yml` workflow (set
  `CFG_CI_WORKFLOW` if renamed). `cfg` looks for the `Build <name>` jobs and
  their `Push verified build output to Cachix` step, so keep those names.
- **`CACHIX_AUTH_TOKEN` repository secret** (Settings → Secrets and variables →
  Actions), a Cachix token with write access to the cache. Without it, the job
  succeeds but skips the push, and `cfg` warns that the rebuild may compile.
- **GitHub API access** for `cfg`: log in once with `gh auth login` (or export
  `GITHUB_TOKEN`). It's optional for a public repository, but unauthenticated
  requests are limited to 60 per hour, so `cfg` then checks every 2 minutes.
  It's required for a private repository.

A fork pushing to its own cache must also change the cache name in `ci.yml`
and the substituter and its public key in
[`system/default.nix`](./system/default.nix).

## Other Configuration Repositories

Some other Git repositories constituting configuration elements.

- My Nix flake (development)
  [environment templates](https://github.com/gfauredev/dev-templates)
  - Submodule [of this repository](./dev-templates/)
  - Used with the command `dev <stack>` (defined in `home/module/shell`)
- My [Typst library](https://gitlab.com/gfauredev/typst-lib)
  - Submodule [of this repository](./home/module/typst/)
  - Symlinked at `$XDG_DATA_HOME/typst/packages/local`

I use a flake in a private repository for private configuration. It takes this
(public) flake as input and extends it where private configuration is needed, as
in the example [`private/`](./private/).

User passwords are stored encrypted with
[sops-nix](https://github.com/Mic92/sops-nix), for which keys must be set up.
The public [`system/module/sops.nix`](./system/module/sops.nix) wires it once
the private flake sets `secrets.sopsFile` for its hosts (as in
[`private/flake.nix`](./private/flake.nix)), so private modules only declare
their extra `sops.secrets` (Wi-Fi PSKs…, see
[`private/system/default.nix`](./private/system/default.nix)).

```sh
# Generate a root-only host age key and print its public key
KEYDIR=/var/lib/sops-nix # /persist/var/lib/sops-nix with root impermanence
sudo install -d -m 0700 -o root -g root "$KEYDIR"
sudo age-keygen -o "$KEYDIR/key.txt"
sudo chmod 0600 "$KEYDIR/key.txt"
sudo age-keygen -y "$KEYDIR/key.txt" # Copy this as host key in .sops.yaml
```

```sh
# Generate an admin age key and print its public key
KEYDIR=~/.config/sops/age
age-keygen -o "$KEYDIR/key.txt"
chmod 0600 "$KEYDIR/key.txt"
age-keygen -y "$KEYDIR/key.txt" # Copy this as admin key in .sops.yaml
```

## Documentation and Learning Resources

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
- [NixOS starter flake configurations](https://github.com/Misterio77/nix-starter-configs)
  - <https://github.com/Misterio77/nix-config/blob/main/flake.nix>
- [Hlissner’s configuration](https://github.com/hlissner/dotfiles)
- [Gvolpe’s flake article](https://gvolpe.com/blog/private-flake)
  - <https://github.com/gvolpe/nix-config/blob/master/flake.nix>
- [Yelite’s configuration article](https://greenfield.blog/posts/private-nix-flake-with-public-subtree)
- [Mitchellh’s configuration](https://github.com/mitchellh/nixos-config)
- <https://determinate.systems/posts/extending-nixos-configurations>

[Config]: https://github.com/gfauredev/nixos-config
[Repository]: https://github.com/gfauredev/nixos-config
[Mirror]: https://gitlab.com/gfauredev/nixos-config
[Nix]: https://nixos.org
[NixOS]: https://nixos.org
[Ventoy]: https://www.ventoy.net
