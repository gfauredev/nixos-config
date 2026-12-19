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
    runtimeEnv = {
      EXEC_HOME_USERS = lib.concatMapStrings (
        u: "${u.name}\t${u.group or "users"}\t${u.home}\n"
      ) execUsers;
      EXEC_HOME_DIRS = lib.concatLines (lib.unique (builtins.concatMap pathPrefixes execHomeDirs));
    };
    text = commonLib.readScript ./script/create-exec-home-dirs.sh;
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
  # GPT partition names, by-partlabel paths the system boots from (disko defaults to disk-main-* on every host)
  espLabel = "${cfg.disk.partLabelPrefix}-esp";
  luksLabel = "${cfg.disk.partLabelPrefix}-luks";
  luksInitKey = "/run/disko-luks-init.key"; # Throwaway key formatting LUKS (TPM2-only) or dummy "password" without TPM2
  hasTpm2Cmd =
    if cfg.tpm2.enable then
      "systemd-cryptenroll --tpm2-device=list 2>/dev/null | grep -q '^/'"
    else
      "false";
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
  # GPT: ESP + LUKS2 (by-partlabel <partLabelPrefix>-esp / <partLabelPrefix>-luks) → Btrfs subvolumes above + swapfile
  disko = {
    enableConfig = cfg.disko.enable; # Generate fileSystems, initrd LUKS & swapDevices only when enabled
    devices.disk.main = {
      type = "disk";
      device = diskDevice;
      content = {
        type = "gpt";
        partitions = {
          ESP = {
            label = espLabel;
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
            label = luksLabel;
            size = "100%";
            content = {
              type = "luks";
              name = luksName;
              # Non-interactive LUKS2 setup: if TPM2 is enabled and present, format with a throwaway random key,
              # enroll a PCR-less/PIN-less TPM2 slot so first boot & Secure Boot enrollment unlock unattended,
              # and wipe the throwaway slot (`tpm-reenroll` later adds a recovery key and PCR 7+15 + optional PIN).
              # Without TPM2, format with dummy passphrase "password" to replace from the booted system.
              passwordFile = luksInitKey;
              preCreateHook = ''
                if ! cryptsetup isLuks "$device"; then
                  if ${hasTpm2Cmd}; then
                    (umask 077 && openssl rand -hex 32 >${luksInitKey})
                  else
                    (umask 077 && printf '%s' password >${luksInitKey})
                  fi
                elif [ ! -s ${luksInitKey} ] && ! cryptsetup status ${luksName} >/dev/null 2>&1; then
                  cryptsetup open "$device" ${luksName}
                fi
              '';
              postCreateHook = ''
                if [ -s ${luksInitKey} ]; then
                  if ${hasTpm2Cmd}; then
                    systemd-cryptenroll \
                      --unlock-key-file=${luksInitKey} \
                      --tpm2-device=auto \
                      --tpm2-pcrs="" \
                      --tpm2-with-pin=no \
                      --wipe-slot=password \
                      "$device"
                  else
                    printf 'WARNING: no TPM2 device found; %s formatted with dummy passphrase "password" — change it after boot!\n' "$device" >&2
                  fi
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
        pkgs.cryptsetup
        pkgs.gawk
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

  # Never switch to (or make default) a generation that would wait forever for partitions missing from this disk
  system.preSwitchChecks.partLabels = lib.mkIf cfg.disko.enable ''
    if [ ! -e /dev/disk/by-partlabel/${espLabel} ] || [ ! -e /dev/disk/by-partlabel/${luksLabel} ]; then
      esp=$(${pkgs.util-linux}/bin/findmnt -no SOURCE /boot 2>/dev/null || true)
      luks=$(${pkgs.cryptsetup}/bin/cryptsetup status ${luksName} 2>/dev/null | ${pkgs.gawk}/bin/awk '$1 == "device:" { print $2 }' || true)
      disk=$(${pkgs.util-linux}/bin/lsblk -npdo PKNAME "$luks" 2>/dev/null || true)
      echo "Partitions ${espLabel} & ${luksLabel} (filesystem.disk.partLabelPrefix) are missing: this system would not boot" >&2
      if [ -n "$esp" ] && [ -n "$luks" ] && [ -n "$disk" ]; then
        # $1: the generation being switched to (its system profile is already set by nixos-rebuild / nh)
        echo "Relabel online in this order (names only, data untouched; older generations expect the old names):" >&2
        echo "  1. Make this generation the boot default while /boot is still mounted (systemd may unmount it" >&2
        echo "     once udev drops its old by-partlabel name):" >&2
        echo "     sudo env NIXOS_NO_CHECK=1 $1/bin/switch-to-configuration boot" >&2
        echo "  2. Rename ESP $esp & LUKS $luks (\"kernel still uses the old partition table\" is expected):" >&2
        echo "     sudo ${pkgs.gptfdisk}/bin/sgdisk -c $(${pkgs.util-linux}/bin/lsblk -no PARTN "$esp"):${espLabel} -c $(${pkgs.util-linux}/bin/lsblk -no PARTN "$luks"):${luksLabel} $disk" >&2
        echo "  3. Reboot. No tpm-reenroll needed: the TPM enrollment is in the LUKS header & its PCRs are unchanged" >&2
        echo "     (don't run it before rebooting: the installed tpm-reenroll still targets the old name)" >&2
      fi
      current=$(${pkgs.util-linux}/bin/lsblk -no PARTLABEL "$luks" 2>/dev/null || true)
      current=''${current%-luks}
      echo "Or keep the current labels: filesystem.disk.partLabelPrefix = \"''${current:-disk-main}\";" >&2
      exit 1
    fi
  '';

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
