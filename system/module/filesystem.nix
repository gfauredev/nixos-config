{ lib, ... }: # Default filesystems
let
  luksDev = "cryptroot";
in
{
  fileSystems."/boot" = {
    device = lib.mkDefault "/dev/nvme0n1p1"; # WARN Replace by actual part UUID
    fsType = "vfat";
    options = [
      "noexec" # Security hardening
      "nodev" # Security hardening
      "nosuid" # Security hardening
      "uid=0" # Ensure everything in the partition belongs to root
      "gid=0" # Ensure everything in the partition belongs to root
      "umask=077" # Make root the only one able to read or write into it
    ];
  };

  boot = {
    initrd.luks.devices.${luksDev} = {
      device = lib.mkDefault "/dev/nvme0n1p2";
      allowDiscards = true;
      bypassWorkqueues = true; # Reduce NVMe latency and CPU overhead
    };
    resumeDevice = lib.mkDefault "/dev/mapper/${luksDev}"; # Use UUID=… instead
    # WARN Set resume_offset in kernelParams to allow resuming from swapfile
  };

  fileSystems = {
    "/" = {
      device = lib.mkDefault "/dev/mapper/${luksDev}"; # WARN Replace with UUID!
      fsType = "btrfs";
      options = [
        "subvol=root"
        "noexec" # Security hardening
        "noatime" # Reduce writes (preserve SSDs)
        "compress=zstd" # Reduce writes and space usage
      ];
    };
    "/home" = {
      device = lib.mkDefault "/dev/mapper/${luksDev}"; # WARN Replace with UUID!
      fsType = "btrfs";
      options = [
        "subvol=home"
        "noexec" # Security hardening NOTE Use bind mounts to allow users to exec
        "nodev" # Security hardening
        "nosuid" # Security hardening
        "noatime" # Reduce writes (preserve SSDs)
        "compress=zstd" # Reduce writes and space usage
      ];
    };
    "/var/log" = {
      device = lib.mkDefault "/dev/mapper/${luksDev}"; # WARN Replace with UUID!
      fsType = "btrfs";
      neededForBoot = true;
      options = [
        "subvol=log"
        "noexec" # Security hardening
        "nodev" # Security hardening
        "nosuid" # Security hardening
        "noatime" # Reduce writes (preserve SSDs)
        "compress=zstd" # Reduce writes and space usage
      ];
    };
    "/nix" = {
      device = lib.mkDefault "/dev/mapper/${luksDev}"; # WARN Replace with UUID!
      fsType = "btrfs";
      options = [
        "subvol=nix"
        "exec" # Just to be explicit
        "nodev" # Security hardening
        "nosuid" # Security hardening
        "noatime" # Reduce writes (preserve SSDs)
        "compress=zstd" # Reduce writes and space usage
      ];
    };
    "/swap" = {
      device = lib.mkDefault "/dev/mapper/${luksDev}"; # WARN Replace with UUID!
      fsType = "btrfs";
      options = [
        "subvol=swap"
        "noexec" # Security hardening
        "nodev" # Security hardening
        "nosuid" # Security hardening
        "noatime" # Reduce writes (preserve SSDs)
      ];
    };
    "/tmp" = {
      device = lib.mkDefault "tmpfs";
      fsType = lib.mkDefault "tmpfs";
      options = [
        "defaults"
        "noexec" # Security hardening (Nix builds use /nix/var/nix/builds)
        "nodev" # Security hardening
        "nosuid" # Security hardening
        "mode=1777"
        "size=6G"
      ];
    };
  };

  # Ensure Btrfs swap subvolume is NOCOW (+C) despite filesystem-wide compress=zstd
  systemd.tmpfiles.rules = [ "h /swap - - - - +C" ];

  # Periodic scrub to detect silent Btrfs bit-rot early
  services.btrfs.autoScrub = {
    enable = lib.mkDefault true;
    interval = lib.mkDefault "monthly";
    fileSystems = lib.mkDefault [ "/" ];
  };

  # Size intentionally omitted so NixOS never recreates /swap/swapfile and invalidates resume_offset
  swapDevices = [
    {
      device = "/swap/swapfile"; # On the dedicated btrfs subvolume
    }
  ];

  system.activationScripts.swapfile-check.text = ''
    if [ ! -f /swap/swapfile ]; then
      printf '\nWARNING: /swap/swapfile does not exist! Create it manually (do NOT use fallocate) with:\n' >&2
      printf '  sudo btrfs filesystem mkswapfile --size 16448M --uuid clear /swap/swapfile\n' >&2
      printf '  sudo swapon /swap/swapfile\n' >&2
      printf '  sudo btrfs inspect-internal map-swapfile -r /swap/swapfile  # set resume_offset=<value>\n\n' >&2
    fi
  '';
}
