{
  config,
  lib,
  pkgs,
  utils,
  ...
}: # Root (/) impermanence backed by Btrfs subvolumes (leaves /home persistent on subvol=home)
let
  inherit (import ../../lib { inherit lib; }) readScript;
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
    environment = {
      CRYPTROOT_DEVICE = config.filesystem.cryptrootDevice;
      OLD_ROOTS_DAYS = toString cfg.oldRootsDays;
    };
    script = readScript ./script/btrfs-wipe-root.sh;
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
      "/etc/nix-flake" # Embedded flake copied by the live ISO installer (world-readable)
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
