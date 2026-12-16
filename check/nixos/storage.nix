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
in
lib.optionals (!isLive) (
  check (
    !(c.filesystem.tpm2.enable or false)
    || builtins.elem "tpm2-device=auto" (cryptroot.crypttabExtraOpts or [ ])
  ) "filesystem.tpm2.enable must add tpm2-device=auto to the cryptroot crypttab options"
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
  )
  ++ check (
    !(builtins.any (d: (if builtins.isAttrs d then d.directory else d) == "/home") (
      c.environment.persistence.${imp.persistPath}.directories or [ ]
    ))
  ) "impermanence must target / and not manage /home"
)
