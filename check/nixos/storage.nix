{
  lib,
  c,
  check,
  isLive,
  ...
}: # Opt-in root impermanence: persistent state must be mounted in initrd and never manage /home
let
  imp = c.filesystem.impermanence;
in
lib.optionals (!isLive && (imp.enable or false)) (
  check (
    (c.fileSystems.${imp.persistPath}.neededForBoot or false) == true
  ) "impermanence persist mount must set neededForBoot = true"
  ++ check (
    c.boot.initrd.systemd.services ? btrfs-wipe-root
  ) "impermanence must define initrd btrfs-wipe-root service"
  ++ check (
    !(builtins.any (d: (if builtins.isAttrs d then d.directory else d) == "/home") (
      c.environment.persistence.${imp.persistPath}.directories or [ ]
    ))
  ) "impermanence must target / and not manage /home"
)
