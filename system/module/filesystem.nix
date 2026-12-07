{
  config,
  lib,
  pkgs,
  ...
}: # Default filesystems
let
  luksDev = "cryptroot";
  execUsers = builtins.attrValues config.user-def.users;
  execHomeDirs = lib.unique config.filesystem.execHomeDirs;
  execBind = path: {
    depends = [ "/home" ];
    device = path;
    fsType = "none"; # Bind mount
    options = [
      "bind" # Mount the directory on itself
      "exec" # Overrides 'noexec' from /home
      "nodev" # Security hardening
      "nosuid" # Security hardening
      "noatime" # Reduce writes (preserve SSDs)
      "nofail" # Don't fail if not present
      "x-systemd.requires=create-exec-home-dirs.service"
      "x-systemd.after=create-exec-home-dirs.service"
    ];
  };
  # Expand relative paths (e.g. ".local/share/containers") into all prefixes so every created parent gets user ownership
  pathPrefixes =
    rel:
    let
      parts = lib.splitString "/" rel;
    in
    lib.genList (i: lib.concatStringsSep "/" (lib.take (i + 1) parts)) (builtins.length parts);
  createExecHomeDirsScript = pkgs.writeShellApplication {
    name = "create-exec-home-dirs";
    runtimeInputs = [ pkgs.coreutils ];
    text = lib.concatStringsSep "\n" (
      builtins.concatMap (
        u:
        let
          group = u.group or "users";
          prefixes = lib.unique (builtins.concatMap pathPrefixes execHomeDirs);
        in
        [
          "[ -d ${lib.escapeShellArg u.home} ] || install -d -m 0700 -o ${lib.escapeShellArg u.name} -g ${lib.escapeShellArg group} ${lib.escapeShellArg u.home}"
        ]
        ++ map (
          rel:
          let
            full = "${u.home}/${rel}";
          in
          "[ -d ${lib.escapeShellArg full} ] || install -d -m 0700 -o ${lib.escapeShellArg u.name} -g ${lib.escapeShellArg group} ${lib.escapeShellArg full}"
        ) prefixes
      ) execUsers
    );
  };
in
{
  fileSystems = {
    "/boot" = {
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
    "/" = {
      device = lib.mkDefault "/dev/mapper/${luksDev}"; # WARN Replace with UUID!
      fsType = "btrfs";
      options = [
        "subvol=root"
        "noexec" # Security hardening
        "noatime" # Reduce writes (preserve SSDs)
        "compress=zstd:1" # Fast NVMe compression, reduces writes and space usage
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
        "compress=zstd:1" # Fast NVMe compression, reduces writes and space usage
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
        "compress=zstd:1" # Fast NVMe compression, reduces writes and space usage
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
        "compress=zstd:1" # Fast NVMe compression, reduces writes and space usage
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
        "compress=zstd:1" # Uniform superblock option; /swap/swapfile uses +C (NOCOW) below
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
  }
  // (builtins.listToAttrs (
    builtins.concatMap (
      u:
      map (dir: {
        name = "${u.home}/${dir}";
        value = execBind "${u.home}/${dir}";
      }) execHomeDirs
    ) execUsers
  ));

  boot = {
    initrd.luks.devices.${luksDev} = {
      device = lib.mkDefault "/dev/nvme0n1p2";
      allowDiscards = true;
      bypassWorkqueues = true; # Reduce NVMe latency and CPU overhead
    };
    resumeDevice = lib.mkDefault "/dev/mapper/${luksDev}"; # Use UUID=… instead
    # Set resume_offset kernelParams to resume after hibernating into swapfile
  };

  systemd = {
    # Ensure Btrfs swap subvolume is NOCOW (+C) despite filesystem-wide compress=zstd:1
    tmpfiles.rules = [ "h /swap - - - - +C" ];
    # Pre-create user-owned execHomeDirs after /home mounts so systemd bind mounts never create them as root:root
    services.create-exec-home-dirs = lib.mkIf (execHomeDirs != [ ]) {
      description = "Create user-owned execHomeDirs mountpoints before bind-mounting";
      after = [ "home.mount" ];
      requires = [ "home.mount" ];
      before = [ "local-fs.target" ];
      wantedBy = [ "local-fs.target" ];
      unitConfig.DefaultDependencies = false;
      serviceConfig = {
        Type = "oneshot";
        RemainAfterExit = true;
        ExecStart = lib.getExe createExecHomeDirsScript;
      };
    };
  };

  # Periodic scrub to detect silent Btrfs bit-rot early
  services.btrfs.autoScrub = {
    enable = lib.mkDefault true;
    interval = lib.mkDefault "monthly";
    fileSystems = lib.mkDefault [ "/" ];
  };

  # Size omitted so NixOS don’t recreates /swap/swapfile invalidating resume_offset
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
      printf '  sudo btrfs inspect-internal map-swapfile -r /swap/swapfile # to set resume_offset kernel param\n\n' >&2
    fi
  '';
}
