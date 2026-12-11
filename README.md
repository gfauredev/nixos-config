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
- [Other configuration repositories](#other-configuration-repositories)
- [GitHub to GitLab push mirroring](#github-to-gitlab-push-mirroring)
- [To Do](#to-do)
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
kernel-level key remapping daemon (replacing [keyd](https://github.com/rvaiya/keyd)),
that allows me to define system-wide Helix/Vim-like motions, layers, and
tap-hold chords.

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

### _1._ Boot, prepare Secure Boot setup

Before booting the installer, consider booting to the UEFI Setup if further
Secure Boot is wanted. If so, remove existing keys (Reset to Setup, Erase all
Settings…), and make sure Secure Boot is enabled.

Then, boot the installer image.

### _2._ Partition, encrypt, format disks

Partition the disks (and label them), like `fdisk /dev/…` or `cfdisk /dev/…`
with at least one EFI System Partition (ESP) about 500 Mo and one for
(encrypted) root.

Setup encryption, like `cryptsetup luksFormat /dev/…` if the chosen file system
doesn’t support its own encryption. Use `cryptsetup open /dev/… cryptroot` to
open (decrypt) it.

Format the partitions, like `mkfs.fat -F 32 -n ESP /dev/…` for the `/boot` one,
or `mkfs.btrfs --label ROOT --compress zstd:1 --subvol root …` for the root.

Consider creating and mounting **subvolumes** (`root`, `persist` for root
impermanence, `nix` store, `home` users, `log` `/var/log`, `swap` `/swap`…) with
file system specific commands. On boot, `system/module/impermanence.nix`
archives the previous `root` subvolume under `old_roots/` (pruned after 30 days)
and creates a fresh `root` while keeping `/home` and opt-in `/persist` state
intact. For a Btrfs swapfile supporting hibernation (no `size` in NixOS
`swapDevices` so the offset never shifts), create it with:

```sh
sudo btrfs filesystem mkswapfile --size 16448M --uuid clear /swap/swapfile
sudo swapon /swap/swapfile
sudo btrfs inspect-internal map-swapfile -r /swap/swapfile # to set resume_offset kernel param
```

### _3._ Other hardware configuration

Run the command `nixos-generate-config --root /mnt --dir .` to create a hardware
config in the working directory. Then, compare with chosen system hardware
configuration and fix it if needed.

Set partitions UUIDs after obtaining them with `lsblk -o NAME,SIZE,UUID,LABEL`.

### _4._ Install from the Nix flake

Use the command `nixos-install -v --root /mnt --flake '/etc/nix-flake#HOST'` to
install the `HOST` specific NixOS System from this flake.

Then user home(s) can be installed with
`home-manager switch --flake /etc/nix-flake#USER@HOST`, and the system can be
updated with my custom helper tool located at
`home/module/shell/script/configure.sh` and mapped to the command `cfg` (`cfg h`
to display usage).

### _5._ Set up Secure Boot

Create Secure Boot keys with `sudo sbctl create-keys`, keeping them in the
default `/var/lib/sbctl` place.

Import the Secure Boot module into the system configuration by adding
`system/module/secureboot.nix` to system `imports = [ ]`, then rebuild the
system with this new configuration.

Check if the machine is ready for Secure Boot enforcement with `sbctl verify`,
which should be the case if you followed step _1._.

Finally, enforce Secure Boot with `sudo sbctl enroll-keys`, then reboot (and
definitively enable Secure Boot in UEFI if needed). You can now check if Secure
Boot is properly enabled with `bootctl status`.

## Other configuration repositories

Some other git repositories constitute configuration elements, but are not
directly included in this flake:

- My Nix flakes (development)
  [environments templates](https://github.com/gfauredev/dev-templates)
  - Used with the command `dev <stack>` (defined in `home/module/shell`)
- My [Typst library](https://gitlab.com/gfauredev/typst-lib)
  - Submoduled [in this repository](./home/module/typst/)
  - Symlinked at `$XDG_DATA_HOME/typst/packages/local`

Additionally, I use a flake in a private repository for private configuration.
It takes this (public) flake as input and extends it where private configuration
is needed, as in the example `private/`.

## GitHub to GitLab push mirroring

The workflow [`.github/workflows/mirror-gitlab.yml`](./.github/workflows/mirror-gitlab.yml)
automatically mirrors all branches and tags from this GitHub repository to
GitLab on every push, ref deletion, or manual `workflow_dispatch`. If the
secret is not configured yet, the job skips cleanly without failing CI.

### Credentials setup

1. **Create the target repository on GitLab** (e.g.
   `https://gitlab.com/gfauredev/nixos-config`, initialized empty with no
   README).
2. **Create a GitLab access token** (least-privilege recommendation: a
   **Project Access Token** under the GitLab project’s
   *Settings → Access Tokens*):
   - **Role:** `Maintainer` (required to force-push / update protected branches
     such as `main`, or `Developer` if branch protection allows it)
   - **Scopes:** `write_repository`
   - *(Alternatively, use a Personal Access Token with the `write_repository`
     scope if mirroring to a personal namespace where project tokens are
     unavailable.)*
3. **Allow force pushes on protected branches (GitLab):** under the GitLab
   project’s *Settings → Repository → Protected branches*, enable **Allowed to
   force push** on `main` (and any protected tags/branches) so history rewrites
   or branch pruning from GitHub never get rejected.
4. **Configure GitHub Actions credentials:** in this GitHub repository’s
   *Settings → Secrets and variables → Actions*:
   - Under **Repository secrets**, create `GITLAB_TOKEN` containing the GitLab
     token from step 2. (The workflow passes it via a temporary `GIT_ASKPASS`
     helper with username `oauth2` so the token never appears in URLs, logs, or
     `.git/config`.)
   - *(Optional)* Under **Repository variables**, override `GITLAB_REPO`
     (default: `${{ github.repository }}`, i.e. `gfauredev/nixos-config`) or
     `GITLAB_HOST` (default: `gitlab.com`) if the GitLab mirror uses a different
     path or self-hosted instance.
5. **Verify & rotate:** trigger **Actions → Mirror to GitLab → Run workflow**
   once to verify the initial sync, and set a reminder to rotate `GITLAB_TOKEN`
   before its GitLab expiration date.

## To Do

- [x] Ensure cached CI builds (cachix) are used to avoid local builds
- [x] Fix GitHub live ISO release to work with immutable releases, keep last 3
- [x] Ensure single press of power button suspends the PC
- [x] Disable keyd, use kanata instead, configure it to provide same features
  - If possible, make `[` Select until letter preceded by space instead
  - Space/Esc double tap toggle
    - `overload(control, timeout(oneshot(capslock), 80, esc))`
    - press space, < 150ms, release space: type space
    - press space, > 150ms, release space: noop
    - press space, press a symbol: use a helixmode binding
    - press a symbol, < 35ms, press space: type space
- [x] Setup impermanence "github:nix-community/impermanence" for / (not /home)
- [x] Install `nh`, configure it, use it in `configure.sh`
- [x] Setup GitHub to GitLab push mirroring for this config
- [x] Package nym (Super-anonymous routing protocol) desktop apps, install them
- [x] Ensure `configure.sh` works for new sibling private/ public/ repos
      architecture (previously public was a submodule of private)
- [x] Allow offline rebuilds with `configure.sh`, probably something like
      `--override-input public path:../public`
- [x] Ensure SMB/CIFS usable, properly configured
- [x] Ensure firewall don’t block VPN, including WireGuard ones
- [x] Ensure sandboxed apps don’t run as root, preferably as my user or similar
- [x] Sandbox antigravity, claude, codex
- [x] (Hyprland) When window is moved out of group via vertical/horizontal move
      keybind, divide the own group height/width to fit that window; especially,
      should properly place window above/below group when removed via up/down
      keybind, even if there’s no window above/below it currently
- [x] In text editors, start harper LSP automatically in supported files, don’t
      start ltex-ls-plus automatically but allow starting it manually at will
- [x] Ensure proper dark theme everywhere, prevent bugs like background and
      foreground with same lightness / illegibly low contrast
- [x] Implement web apps with no (or electron) desktop version as Firefox
      Taskbar Tabs (potentially in Containers), with quick launch desktop
      entries
  - [ProtonMail](https://mail.proton.me)
  - [Framagenda](https://framagenda.org)
  - [Discord](https://discord.com)
  - [Fluxer](https://fluxer.com)
  - [WhatsApp](https://web.whatsapp.com)
  - [Teams](https://teams.cloud.microsoft)
  - Actual [localhost](https://actual.localhost) /
    [demo](https://demo.actualbudget.org)
  - Implement also as Chromium PWAs to compare
- [x] Fix completions after sudo in Nushell
- [x] Ensure Nushell properly uses all the fish and carapace completions,
      currently, a lot don’t work properly like ip, nft…
- [x] Ensure closing laptop lid while no external monitors are plugged always
      locks session, even with active idle or sleep inhibitors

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
