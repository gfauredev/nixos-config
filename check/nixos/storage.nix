{
  lib,
  c,
  check,
  isLive,
  ...
}: # Root LUKS TPM2 unlock, Secure Boot firmware updates & opt-in root impermanence (state mounted in initrd, never /home)
let
  imp = c.filesystem.impermanence;
  cryptroot = c.boot.initrd.luks.devices.cryptroot or { };
  hasMountOpts =
    mp: required:
    let
      opts = c.fileSystems.${mp}.options or [ ];
    in
    c.fileSystems ? ${mp} && lib.all (o: builtins.elem o opts) required;
  persistDirs = map (d: if builtins.isAttrs d then d.directory else d) (
    c.environment.persistence.${imp.persistPath}.directories or [ ]
  );
  hasPersist = dir: builtins.elem dir persistDirs;
in
lib.optionals (!isLive) (
  check (
    !(c.filesystem.tpm2.enable or false)
    || builtins.elem "tpm2-device=auto" (cryptroot.crypttabExtraOpts or [ ])
  ) "filesystem.tpm2.enable must add tpm2-device=auto to the cryptroot crypttab options"
  ++ check c.services.btrfs.autoScrub.enable "machines must enable services.btrfs.autoScrub for bit-rot detection"
  ++ check c.services.smartd.enable "machines must enable services.smartd for drive health monitoring"
  ++ check (
    (c.fileSystems."/var/log".neededForBoot or false) == true
  ) "/var/log must set neededForBoot = true to preserve early boot logs"
  ++ check (
    (c.fileSystems."/tmp".fsType or "") == "tmpfs"
    && hasMountOpts "/tmp" [
      "noexec"
      "nodev"
      "nosuid"
    ]
  ) "/tmp must be a hardened tmpfs (noexec, nodev, nosuid)"
  ++ check (hasMountOpts "/boot" [
    "umask=077"
    "noexec"
    "nodev"
    "nosuid"
  ]) "/boot ESP must enforce umask=077, noexec, nodev, nosuid"
  ++ check (lib.all
    (
      mp:
      hasMountOpts mp [
        "noatime"
        "compress=zstd:1"
      ]
    )
    [
      "/"
      "/home"
      "/nix"
      "/var/log"
      "/swap"
    ]
  ) "Btrfs subvolumes must mount with noatime and compress=zstd:1"
  ++ check (
    !(c.services.fwupd.enable && c.boot.lanzaboote.enable)
    || (
      let
        unit = c.systemd.services.fwupd-efi or { };
        svc = unit.serviceConfig or { };
      in
      (c.systemd.services ? fwupd-efi)
      && !(c.systemd.services ? fwupd-efi-sign)
      && (unit.unitConfig.ConditionPathExists or "") != ""
      && (svc.PrivateNetwork or false) == true
      && (svc.ProtectSystem or false) == "strict"
      && (svc.NoNewPrivileges or false) == true
    )
  ) "fwupd under Lanzaboote Secure Boot must use a single hardened fwupd-efi unit"
)
++ lib.optionals (!isLive && (imp.enable or false)) (
  check (
    (c.fileSystems.${imp.persistPath}.neededForBoot or false) == true
  ) "impermanence persist mount must set neededForBoot = true"
  ++ check (
    c.boot.initrd.systemd.services ? btrfs-wipe-root
  ) "impermanence must define initrd btrfs-wipe-root service"
  ++ check (lib.hasInfix ".impermanence-seeded" (
    c.boot.initrd.systemd.services.btrfs-wipe-root.script or ""
  )) "impermanence btrfs-wipe-root must seed state via sentinel even when disko pre-creates persist"
  ++ lib.optionals c.boot.lanzaboote.enable (
    check (lib.hasPrefix "${imp.persistPath}/" (toString c.boot.lanzaboote.pkiBundle)) "Lanzaboote pkiBundle must live under persistPath when impermanence is enabled"
    ++ check (hasPersist "/var/lib/sbctl") "impermanence must persist /var/lib/sbctl when Lanzaboote is enabled"
  )
  ++ check (
    hasPersist "/var/lib/nixos" && hasPersist "/etc/NetworkManager/system-connections"
  ) "impermanence must persist /var/lib/nixos and NetworkManager system-connections"
  ++ lib.optionals c.hardware.bluetooth.enable (
    check (hasPersist "/var/lib/bluetooth") "impermanence must persist /var/lib/bluetooth when Bluetooth is enabled"
  )
  ++ lib.optionals c.services.fprintd.enable (
    check (hasPersist "/var/lib/fprint") "impermanence must persist /var/lib/fprint when fprintd is enabled"
  )
  ++ lib.optionals c.services.printing.enable (
    check (hasPersist "/var/lib/cups") "impermanence must persist /var/lib/cups when printing is enabled"
  )
  ++ lib.optionals c.services.samba.enable (
    check (hasPersist "/var/lib/samba") "impermanence must persist /var/lib/samba when Samba is enabled"
  )
  ++ lib.optionals c.virtualisation.libvirtd.enable (
    check (hasPersist "/var/lib/libvirt") "impermanence must persist /var/lib/libvirt when libvirtd is enabled"
  )
  ++ lib.optionals c.services.qbittorrent.enable (
    check (hasPersist c.services.qbittorrent.profileDir) "impermanence must persist qBittorrent profileDir"
  )
  ++ lib.optionals c.services.autobrr.enable (
    check (hasPersist "/var/lib/autobrr") "impermanence must persist /var/lib/autobrr when Autobrr is enabled"
  )
  ++ lib.optionals c.services.caddy.enable (
    check (hasPersist "/var/lib/caddy") "impermanence must persist /var/lib/caddy when Caddy is enabled"
  )
  ++ lib.optionals c.services.openssh.enable (
    check (hasPersist "/etc/ssh") "impermanence must persist /etc/ssh when OpenSSH is enabled"
  )
  ++ lib.optionals (c.services.nym-vpnd.enable or false) (
    check (hasPersist "/var/lib/nym-vpnd") "impermanence must persist /var/lib/nym-vpnd when nym-vpnd is enabled"
  )
  ++ check (!(hasPersist "/home")) "impermanence must target / and not manage /home"
)
