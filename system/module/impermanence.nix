{
  config,
  lib,
  pkgs,
  utils,
  ...
}: # Root (/) impermanence backed by Btrfs subvolumes (leaves /home persistent on subvol=home)
let
  cfg = config.filesystem.impermanence;
  persist = cfg.persistPath;
  cryptrootDevUnit = "${utils.escapeSystemdPath config.filesystem.cryptrootDevice}.device";
  persistMountUnit = "sysroot${utils.escapeSystemdPath persist}.mount";
in
lib.mkIf cfg.enable {
  # Mounted from the `persist` subvolume declared in filesystem.nix, in initrd so state is there before activation
  fileSystems.${persist}.neededForBoot = true;

  boot.initrd.systemd.services.btrfs-wipe-root = {
    description = "Archive previous Btrfs root subvolume and create a fresh root";
    wantedBy = [ "initrd.target" ];
    after = [
      "systemd-cryptsetup@cryptroot.service"
      cryptrootDevUnit
      # Allow hibernation resume before modifying root subvolume
      "local-fs-pre.target"
    ];
    requires = [ cryptrootDevUnit ];
    before = [
      "sysroot.mount"
      persistMountUnit
    ];
    unitConfig.DefaultDependencies = false;
    path = [
      pkgs.btrfs-progs
      pkgs.coreutils
      pkgs.findutils
      pkgs.util-linux
    ];
    serviceConfig.Type = "oneshot";
    script = ''
      set -eu
      mkdir -p /btrfs_tmp
      mount -t btrfs -o subvolid=5 ${lib.escapeShellArg config.filesystem.cryptrootDevice} /btrfs_tmp
      trap 'umount /btrfs_tmp' EXIT

      # Create persist subvolume if missing (disko pre-creates an empty one on fresh installs)
      if [ ! -e /btrfs_tmp/persist ]; then
        btrfs subvolume create /btrfs_tmp/persist
      fi

      # First-boot migration safety: seed existing host state once before archiving root
      if [ ! -e /btrfs_tmp/persist/.impermanence-seeded ]; then
        if [ -d /btrfs_tmp/root ] && [ ! -e /btrfs_tmp/persist/var/lib/nixos ]; then
          for rel in \
            etc/machine-id \
            etc/nix/netrc \
            etc/nixos \
            etc/NetworkManager/system-connections \
            etc/nym \
            etc/secrets \
            etc/ssh \
            var/lib/NetworkManager \
            var/lib/autobrr \
            var/lib/bluetooth \
            var/lib/boltd \
            var/lib/caddy \
            var/lib/chrony \
            var/lib/colord \
            var/lib/cups \
            var/lib/flatpak \
            var/lib/fprint \
            var/lib/fwupd \
            var/lib/libvirt \
            var/lib/nixos \
            var/lib/nym-vpnd \
            var/lib/power-profiles-daemon \
            var/lib/private \
            var/lib/qBittorrent \
            var/lib/samba \
            var/lib/sbctl \
            var/lib/sops-nix \
            var/lib/systemd/backlight \
            var/lib/systemd/coredump \
            var/lib/systemd/rfkill \
            var/lib/systemd/timers \
            var/lib/upower
          do
            src="/btrfs_tmp/root/$rel"
            dst="/btrfs_tmp/persist/$rel"
            if [ -e "$src" ] && [ ! -e "$dst" ]; then
              mkdir -p "''${dst%/*}"
              cp -a "$src" "$dst"
            fi
          done
        fi
        touch /btrfs_tmp/persist/.impermanence-seeded
      fi

      if [ -e /btrfs_tmp/root ]; then
        mkdir -p /btrfs_tmp/old_roots
        timestamp=$(date --date="@$(stat -c %Y /btrfs_tmp/root)" "+%Y-%m-%d_%H:%M:%S")
        if [ -e "/btrfs_tmp/old_roots/$timestamp" ]; then
          timestamp="$timestamp-$(date +%s)"
        fi
        mv /btrfs_tmp/root "/btrfs_tmp/old_roots/$timestamp"
      fi

      # Create the fresh root BEFORE pruning so a failed prune (e.g. ENOSPC) can never leave sysroot without a root subvolume
      btrfs subvolume create /btrfs_tmp/root

      # Prune archived roots older than retention window (best effort: never fatal for boot)
      if [ -d /btrfs_tmp/old_roots ]; then
        find /btrfs_tmp/old_roots -mindepth 1 -maxdepth 1 -mtime +${toString cfg.oldRootsDays} | while IFS= read -r old; do
          btrfs subvolume delete --recursive "$old" || echo "btrfs-wipe-root: failed to prune $old" >&2
        done || true
      fi
    '';
  };

  environment.persistence.${persist} = {
    enable = true;
    hideMounts = true;
    directories = [
      "/var/lib/nixos" # Declarative UID/GID allocation map
      "/var/lib/systemd/coredump"
      "/var/lib/systemd/timers"
      "/var/lib/systemd/backlight"
      "/var/lib/systemd/rfkill"
      {
        directory = "/etc/NetworkManager/system-connections";
        mode = "0700";
      }
      "/var/lib/NetworkManager"
      "/var/lib/chrony"
      "/var/lib/fwupd"
      "/var/lib/upower"
      "/var/lib/power-profiles-daemon"
      {
        directory = "/var/lib/private"; # DynamicUser state dirs (e.g. Actual Budget)
        mode = "0700";
      }
      {
        directory = "/etc/secrets";
        mode = "0700";
      }
    ]
    ++ lib.optionals config.boot.lanzaboote.enable [
      {
        directory = "/var/lib/sbctl"; # Secure Boot keys
        mode = "0700";
      }
    ]
    ++ lib.optionals config.hardware.bluetooth.enable [
      {
        directory = "/var/lib/bluetooth";
        mode = "0700";
      }
    ]
    ++ lib.optionals config.services.fprintd.enable [
      {
        directory = "/var/lib/fprint";
        mode = "0700";
      }
    ]
    ++ lib.optionals config.services.printing.enable [
      "/var/lib/cups"
      "/var/lib/colord"
    ]
    ++ lib.optionals config.services.hardware.bolt.enable [
      "/var/lib/boltd"
    ]
    ++ lib.optionals config.services.samba.enable [
      "/var/lib/samba"
    ]
    ++ lib.optionals config.virtualisation.libvirtd.enable [
      "/var/lib/libvirt"
    ]
    ++ lib.optionals config.services.qbittorrent.enable [
      {
        directory = config.services.qbittorrent.profileDir;
        user = config.services.qbittorrent.user;
        group = config.services.qbittorrent.group;
      }
    ]
    ++ lib.optionals config.services.autobrr.enable [
      {
        directory = "/var/lib/autobrr";
        user = "autobrr";
        group = "autobrr";
        mode = "0700";
      }
    ]
    ++ lib.optionals config.services.caddy.enable [
      {
        directory = "/var/lib/caddy";
        user = config.services.caddy.user;
        group = config.services.caddy.group;
        mode = "0700";
      }
    ]
    ++ lib.optionals config.services.openssh.enable [
      "/etc/ssh"
    ]
    ++ lib.optionals (config.services.nym-vpnd.enable or false) [
      "/var/lib/nym-vpnd"
      "/etc/nym"
    ];
    files = [
      "/etc/machine-id"
    ];
  };
}
