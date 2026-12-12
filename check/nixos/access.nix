{
  lib,
  c,
  check,
  isLive,
  ...
}: # Accounts, privilege escalation and boot-time tampering
check (!c.users.mutableUsers) "users.mutableUsers must be false"
++ check (
  c.security.sudo-rs.enable && !c.security.sudo.enable
) "security.sudo-rs must replace legacy security.sudo"
++ check (
  !c.programs.fuse.userAllowOther
) "programs.fuse.userAllowOther must stay false (lets any user expose FUSE mounts to root)"
++ lib.optionals (!isLive) (
  check (
    c.users.users.root.hashedPassword == null && c.users.users.root.password == null
  ) "root login password must be disabled"
  ++ check (!c.boot.loader.systemd-boot.editor) "systemd-boot editor must be disabled"
  ++ lib.optionals c.boot.lanzaboote.enable (
    check (!(c.boot.lanzaboote.settings.editor or true)) "Lanzaboote boot entry editor must be disabled"
  )
  ++ lib.optionals c.services.openssh.enable (
    check (
      (c.services.openssh.settings.PasswordAuthentication or true) == false
    ) "SSH PasswordAuthentication must be false"
    ++ check (
      (c.services.openssh.settings.PermitRootLogin or "yes") == "no"
    ) "SSH PermitRootLogin must be no"
  )
)
++ lib.optionals isLive (
  check (
    !c.security.sudo-rs.wheelNeedsPassword
  ) "Live ISO must set security.sudo-rs.wheelNeedsPassword = false"
)
