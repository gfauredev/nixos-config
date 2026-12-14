{
  config,
  lib,
  pkgs,
  ...
}: # Default filesystems
let
  commonLib = import ../../lib { inherit lib; };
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

  cfg = config.filesystem;
  imp = cfg.impermanence;
  btrfsDefaults = [
    "noatime" # Reduce writes (preserve SSDs)
    "compress=zstd:1" # Fast NVMe compression, reduces writes and space usage
  ];
  hardened = [
    "noexec" # Security hardening
    "nodev" # Security hardening
    "nosuid" # Security hardening
  ];
  # Single source of truth for the Btrfs subvolumes inside LUKS, shared by disko and hand-installed hosts
  subvolumes = {
    root = {
      mountpoint = "/";
      options = [ "noexec" ] ++ btrfsDefaults; # Security hardening (setuid wrappers live in /run)
    };
    home = {
      mountpoint = "/home";
      options = hardened ++ btrfsDefaults; # NOTE Use execHomeDirs bind mounts to allow users to exec
    };
    log = {
      mountpoint = "/var/log";
      options = hardened ++ btrfsDefaults;
    };
    nix = {
      mountpoint = "/nix";
      options = [
        "exec" # Just to be explicit
        "nodev"
        "nosuid"
      ]
      ++ btrfsDefaults;
    };
    swap = {
      mountpoint = "/swap";
      options = hardened ++ btrfsDefaults; # Uniform superblock option; /swap/swapfile uses +C (NOCOW)
    };
    # Always created by disko so impermanence can be enabled later, only mounted when enabled
    persist = {
      mountpoint = if imp.enable then imp.persistPath else null;
      options = hardened ++ btrfsDefaults;
    };
  };
  mountedSubvolumes = lib.filterAttrs (_: sv: sv.mountpoint != null) subvolumes;
  espOptions = hardened ++ [
    "uid=0" # Ensure everything in the partition belongs to root
    "gid=0" # Ensure everything in the partition belongs to root
    "umask=077" # Make root the only one able to read or write into it
  ];
  luksName = "cryptroot";
  luksInitKey = "/run/disko-luks-init.key"; # Throwaway random key formatting LUKS, wiped once the recovery key is enrolled
  luksSettings = {
    allowDiscards = true; # Trade some confidentiality for performance and durability
    bypassWorkqueues = true; # Reduce NVMe latency and CPU overhead
  };
  # by-id name built by udev (whitespace in ID_MODEL replaced by "_"), never a reorderable /dev/nvmeXnY or /dev/sdX
  diskDevice =
    if cfg.disk.device != null then
      cfg.disk.device
    else if cfg.disk.model != null && cfg.disk.serial != null then
      "/dev/disk/by-id/${cfg.disk.bus}-${
        builtins.replaceStrings [ " " ] [ "_" ] cfg.disk.model
      }_${cfg.disk.serial}"
    else
      "/dev/disk/by-id/UNSET-set-filesystem.disk.model-and-serial"; # Nonexistent: the disko script fails safely
in
{
  fileSystems = lib.mkMerge [
    # Hand-installed hosts (disko generates the equivalent from disko.devices below)
    (lib.mkIf (!cfg.disko.enable) (
      {
        "/boot" = {
          device = lib.mkDefault cfg.espDevice;
          fsType = "vfat";
          options = espOptions;
        };
      }
      // lib.mapAttrs' (
        name: sv:
        lib.nameValuePair sv.mountpoint {
          device = lib.mkDefault cfg.cryptrootDevice;
          fsType = "btrfs";
          options = [ "subvol=${name}" ] ++ sv.options;
        }
      ) mountedSubvolumes
    ))
    {
      "/var/log".neededForBoot = true; # Mounted in initrd, keeps early boot logs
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
    (builtins.listToAttrs (
      builtins.concatMap (
        u:
        map (dir: {
          name = "${u.home}/${dir}";
          value = execBind "${u.home}/${dir}";
        }) execHomeDirs
      ) execUsers
    ))
  ];

  boot.initrd.luks.devices.${luksName} = lib.mkMerge [
    (lib.mkIf (!cfg.disko.enable) ({ device = lib.mkDefault cfg.luksDevice; } // luksSettings))
    # TPM2 (+ PIN) unlock with the token enrolled by `tpm-reenroll` (see README); without one, or when the TPM refuses
    # (PCR change, dictionary-attack lockout), systemd-cryptsetup falls back to the passphrase/recovery key prompt
    {
      crypttabExtraOpts = lib.mkIf cfg.tpm2.enable [
        "tpm2-device=auto"
        "tpm2-measure-pcr=yes" # Extend PCR 15 with the volume key once unlocked: enrollments bound to 15=0 only unseal before
        "token-timeout=10s" # Stop waiting for a missing/slow TPM sooner than the 30s default
      ];
    }
  ];
  # No resumeDevice: systemd resumes from the HibernateLocation EFI variable (device + swapfile
  # offset written at hibernation), whereas resume= without resume_offset= reads offset 0 and fails

  # Destructive installer layout (nix build .#nixosConfigurations.HOST.config.system.build.diskoScript, see README)
  # GPT: ESP + LUKS2 (by-partlabel disk-main-ESP / disk-main-luks) → Btrfs subvolumes above + swapfile
  disko = {
    enableConfig = cfg.disko.enable; # Generate fileSystems, initrd LUKS & swapDevices only when enabled
    devices.disk.main = {
      type = "disk";
      device = diskDevice;
      content = {
        type = "gpt";
        partitions = {
          ESP = {
            size = cfg.disk.espSize;
            type = "EF00";
            content = {
              type = "filesystem";
              format = "vfat";
              extraArgs = [
                "-F"
                "32"
                "-n"
                "ESP"
              ];
              mountpoint = "/boot";
              mountOptions = espOptions;
            };
          };
          luks = {
            size = "100%";
            content = {
              type = "luks";
              name = luksName;
              # No passphrase to type: a throwaway random key formats the volume and enrolls a random recovery key
              # (printed, keyboard layout independent, store it in the password manager), then its keyslot is wiped:
              # the recovery key unlocks until TPM2 enrollment (tpm-reenroll, see README)
              passwordFile = luksInitKey;
              preCreateHook = ''
                if ! cryptsetup isLuks "$device"; then
                  (umask 077 && openssl rand -hex 32 >${luksInitKey})
                elif [ ! -s ${luksInitKey} ] && ! cryptsetup status ${luksName} >/dev/null 2>&1; then
                  cryptsetup open "$device" ${luksName} # Formatted by a previous run: unlock with the recovery key
                fi
              '';
              enrollRecovery = true;
              postCreateHook = ''
                if [ -s ${luksInitKey} ]; then
                  systemd-cryptenroll --unlock-key-file=${luksInitKey} --wipe-slot=password "$device"
                  rm -f ${luksInitKey}
                fi
              '';
              extraFormatArgs = [
                "--type"
                "luks2"
              ];
              settings = luksSettings;
              content = {
                type = "btrfs";
                extraArgs = [
                  "-f"
                  "-L"
                  "ROOT"
                ];
                subvolumes = lib.mapAttrs (_: sv: {
                  inherit (sv) mountpoint;
                  mountOptions = if sv.mountpoint != null then sv.options else [ "defaults" ]; # Unmounted: disko default
                  swap = lib.optionalAttrs (sv.mountpoint == "/swap") {
                    swapfile.size = cfg.disk.swapSize; # btrfs filesystem mkswapfile (NOCOW, never fallocate)
                  };
                }) subvolumes;
              };
            };
          };
        };
      };
    };
  };
  # Re-enroll TPM2 after Secure Boot enrolment, firmware/dbx updates or to toggle the PIN (see README)
  environment.systemPackages = lib.mkIf cfg.tpm2.enable [
    (pkgs.writeShellApplication {
      name = "tpm-reenroll";
      runtimeInputs = [
        pkgs.coreutils
        pkgs.gnugrep
        pkgs.systemd
      ];
      text = ''
        LUKS_DEVICE=${lib.escapeShellArg config.boot.initrd.luks.devices.${luksName}.device}
        TPM2_PCRS=${lib.escapeShellArg cfg.tpm2.pcrs}
        TPM2_PIN=${if cfg.tpm2.pin then "yes" else "no"}
      ''
      + commonLib.readScript ../../script/tpm-reenroll.sh;
    })
  ];

  # Impermanence initrd unit mounts the Btrfs top level from the unlocked LUKS mapping
  filesystem.cryptrootDevice = lib.mkIf cfg.disko.enable (lib.mkForce "/dev/mapper/${luksName}");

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

  # Size omitted so NixOS never recreates /swap/swapfile (created once with btrfs mkswapfile, by disko when enabled)
  swapDevices = lib.mkIf (!cfg.disko.enable) [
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
