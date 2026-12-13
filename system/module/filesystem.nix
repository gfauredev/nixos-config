{
  config,
  lib,
  pkgs,
  ...
}: # Default filesystems
let
  commonLib = import ../../lib { inherit lib; };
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
  # Expand relative paths (e.g. ".local/share/containers") into all prefixes so every created parent gets verified and user-owned
  pathPrefixes =
    rel:
    let
      parts = lib.splitString "/" rel;
    in
    lib.genList (i: lib.concatStringsSep "/" (lib.take (i + 1) parts)) (builtins.length parts);
  createExecHomeDirsScript = pkgs.writeShellApplication {
    name = "create-exec-home-dirs";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.util-linux
    ];
    text = ''
      ensure_safe_dir() {
        user="$1"
        home_real="$2"
        target="$3"

        if [ -L "$target" ]; then
          printf 'create-exec-home-dirs: refusing symlinked execHomeDir component: %s\n' "$target" >&2
          exit 1
        fi
        if [ ! -e "$target" ]; then
          runuser -u "$user" -- mkdir -m 0700 "$target"
        fi
        if [ -L "$target" ] || [ ! -d "$target" ]; then
          printf 'create-exec-home-dirs: expected real directory at %s\n' "$target" >&2
          exit 1
        fi
        target_real=$(realpath -e "$target")
        case "$target_real" in
        "$home_real"/*) ;;
        *)
          printf 'create-exec-home-dirs: %s resolves outside %s (%s)\n' "$target" "$home_real" "$target_real" >&2
          exit 1
          ;;
        esac
      }

      ${lib.concatStringsSep "\n" (
        builtins.concatMap (
          u:
          let
            group = u.group or "users";
            prefixes = lib.unique (builtins.concatMap pathPrefixes execHomeDirs);
            homeArg = lib.escapeShellArg u.home;
            userArg = lib.escapeShellArg u.name;
            groupArg = lib.escapeShellArg group;
          in
          [
            ''
              if [ -L ${homeArg} ]; then
                printf 'create-exec-home-dirs: refusing symlinked home directory: %s\n' ${homeArg} >&2
                exit 1
              fi
              if [ ! -d ${homeArg} ]; then
                install -d -m 0700 -o ${userArg} -g ${groupArg} ${homeArg}
              fi
              home_real=$(realpath -e ${homeArg})
            ''
          ]
          ++ map (
            rel:
            let
              full = "${u.home}/${rel}";
            in
            ''ensure_safe_dir ${userArg} "$home_real" ${lib.escapeShellArg full}''
          ) prefixes
        ) execUsers
      )}
    '';
  };
  swapfileIndent = lib.concatMapStringsSep "\n" (line: "  ${line}") (
    lib.splitString "\n" commonLib.swapfileInstructions
  );
in
{
  fileSystems = {
    "/boot" = {
      device = lib.mkDefault config.filesystem.espDevice;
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
      device = lib.mkDefault config.filesystem.cryptrootDevice;
      fsType = "btrfs";
      options = [
        "subvol=root"
        "noexec" # Security hardening
        "noatime" # Reduce writes (preserve SSDs)
        "compress=zstd:1" # Fast NVMe compression, reduces writes and space usage
      ];
    };
    "/home" = {
      device = lib.mkDefault config.filesystem.cryptrootDevice;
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
      device = lib.mkDefault config.filesystem.cryptrootDevice;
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
      device = lib.mkDefault config.filesystem.cryptrootDevice;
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
      device = lib.mkDefault config.filesystem.cryptrootDevice;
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
      device = lib.mkDefault config.filesystem.luksDevice;
      allowDiscards = true; # Trade some confidentiality for performance and durability
      bypassWorkqueues = true; # Reduce NVMe latency and CPU overhead
    };
    # No resumeDevice: systemd resumes from the HibernateLocation EFI variable (device + swapfile
    # offset written at hibernation), whereas resume= without resume_offset= reads offset 0 and fails
  };

  systemd = {
    # Ensure Btrfs swap subvolume is NOCOW (+C) despite filesystem-wide compress=zstd:1
    tmpfiles.rules = [ "h /swap - - - - +C" ];
    # Pre-create user-owned execHomeDirs unprivileged after /home mounts and refuse symlinks before bind-mounting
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

  # Size omitted so NixOS never recreates /swap/swapfile (created once with btrfs mkswapfile)
  swapDevices = [
    {
      device = "/swap/swapfile"; # On the dedicated btrfs subvolume
    }
  ];

  system.activationScripts.swapfile-check.text = ''
    if [ ! -f /swap/swapfile ]; then
      printf '\nWARNING: /swap/swapfile does not exist! Create it manually (do NOT use fallocate) with:\n%s\n\n' ${lib.escapeShellArg swapfileIndent} >&2
    fi
  '';
}
