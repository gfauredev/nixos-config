---
lang: en
---

# My NixOS flake systems and homes configurations

<!--toc:start-->

- [Conventions of this repository](#conventions-of-this-repository)
- [NixOS’ setup instructions](#nixos-setup-instructions)
  - [_0._ Build the installer image](#0-build-the-installer-image)
  - [_1._ Partition, encrypt, format disks](#1-partition-encrypt-format-disks)
  - [_2._ Other hardware configuration](#2-other-hardware-configuration)
  - [_3._ Install from the Nix flake](#3-install-from-the-nix-flake)
  - [_4._ Set up Secure Boot](#4-set-up-secure-boot)
- [Other configuration repositories](#other-configuration-repositories)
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

Added to that, the amazing [keyd](https://github.com/rvaiya/keyd) kernel-level
key remapping daemon, that allows me to define system-wide Vim-like motions and
chords.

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

I also am a big fan of [direnv](https://direnv.net) along Nix flake’s dev shells
to manage all my development environments declaratively, and activate them
effortlessly with my `dev` command (defined in `home/module/shell`).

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

### _1._ Partition, encrypt, format disks

Partition the disks (and label them), like `fdisk /dev/mapper/cryptroot` or
`cfdisk /dev/mapper/cryptroot` for the LUKS encrypted partition.

Setup encryption, like `cryptsetup luksFormat /dev/…` if the chosen file system
doesn’t support its own encryption. Use `cryptsetup open /dev/… cryptroot` to
open (decrypt) it.

Format the partitions, like `mkfs.fat -F 32 /dev/… -n ESP` for the `/boot` one.

Consider creating and mounting **subvolumes** (for root, [Nix] store, users,
logs at `/var/log`, swap at `/swap`…) with file system specific commands. For a
Btrfs swapfile supporting hibernation (no `size` in NixOS `swapDevices` so the
offset never shifts), create it with:

```sh
sudo btrfs filesystem mkswapfile --size 16448M --uuid clear /swap/swapfile
sudo swapon /swap/swapfile
sudo btrfs inspect-internal map-swapfile -r /swap/swapfile # to set resume_offset kernel param
```

### _2._ Other hardware configuration

Run the command `nixos-generate-config --root /mnt --dir .` to create a hardware
config in the working directory. Then, compare with chosen system hardware
configuration and fix it if needed.

Set partitions UUIDs after obtaining them with `lsblk -o NAME,SIZE,UUID,LABEL`.

### _3._ Install from the Nix flake

Use the command `nixos-install -v --root /mnt --flake '~/.nix-flake#HOST'` to
install the `HOST` specific NixOS System from this flake.

Then user home(s) can be installed with
`home-manager switch --flake ~/.nix-flake#USER@HOST`, and the system can be
updated with my custom helper tool located at
`home/module/shell/script/configure.sh` and mapped to the command `cfg` (`cfg h`
to display usage).

### _4._ Set up Secure Boot

Create Secure Boot keys with `sudo sbctl create-keys`, keeping them in the
default `/var/lib/sbctl` place.

Import the Secure Boot module into the system configuration by adding
`system/module/secureboot.nix` to system `imports = [ ]`, then rebuild the
system with this new configuration.

Check if the machine is ready for Secure Boot enforcement with `sbctl verify`,
if not (which should be the case if you are here, the system booted) reboot to
the UEFI Setup, remove existing keys (Reset to Setup, Erase all Settings…), and
make sure Secure Boot is enabled.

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
  - Cloned at `$XDG_DATA_HOME/typst/packages/local`

Additionally, I use a flake in a private repository for private configuration.
It takes this (public) flake as input and extends it where private configuration
is needed, as depicted for example in `private/`.

## To Do

- [x] Declaratively configure qBittorrent, partly in private (`torrent.interface` + `private/system/default.nix`)
  - Enforced to VPN network interface across restarts/reboots via `serverConfig` + fail-closed `nftables` killswitch
- [ ] (Hyprland) When window is moved out of group via vertical/horizontal move
      keybind, divide the own group height/width to fit that window; especially,
      should properly place window above/below group when removed via up/down
      keybind, even if there’s no window above/below it currently
- [ ] In text editors, start harper LSP automatically in supported files, don’t
      start ltex-ls-plus automatically but allow starting it manually at will
- [ ] Ensure proper dark theme everywhere, prevent bugs like background and
      foreground with same lightness / illegibly low contrast
- [ ] Implement web apps with no (or electron) desktop version as Firefox
      Taskbar Tabs (potentially in Containers), with quick launch desktop
      entries
  - ProtonMail
  - Framagenda
  - Discord
  - Fluxer
  - WhatsApp
  - Teams
  - Actual (client)
  - Implement also as Chromium PWAs to compare
- [ ] Fix completions after sudo in Nushell
- [ ] Ensure Nushell properly uses all the fish and carapace completions,
      currently, a lot don’t work properly like ip, nft…
- [ ] Ensure closing laptop lid while no external monitors are plugged always
      locks session, even with active idle or sleep inhibitors
- [ ] Keyd
  - Make `[` Select until letter preceded by space instead
  - Space/Esc double tap toggle
    - `overload(control, timeout(oneshot(capslock), 80, esc))`
    - press space, < 150ms, release space: type space
    - press space, > 150ms, release space: noop
    - press space, press a symbol: use a helixmode binding
    - press a symbol, < 35ms, press space: type space
  - Consider switching to Kanata
- [ ] Package local French grammar checker grammalecte CLI/server and Chromium
      extension, configure it for text editors and Chromium
- [ ] Setup impermanence "github:nix-community/impermanence" amnesiac root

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
