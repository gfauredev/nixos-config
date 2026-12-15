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
  ++ lib.optionals (c.services.fprintd.enable or false) (
    check (
      c.security.pam.services.sudo.fprintAuth or false
    ) "sudo PAM service must enable fprintAuth when fprintd is enabled"
    ++ check (
      c.security.pam.services.sudo-i.fprintAuth or false
    ) "sudo-i PAM service must enable fprintAuth when fprintd is enabled"
    ++ check (
      !(c.security.pam.services.login.fprintAuth or false)
    ) "login PAM service must disable fprintAuth so GNOME Keyring unlocks with password"
    ++ check (
      !(c.security.pam.services.hyprlock.fprintAuth or false)
    ) "hyprlock PAM service must disable fprintAuth (hyprlock uses native D-Bus fprintd)"
  )
)
++ lib.optionals isLive (
  check (
    !c.security.sudo-rs.wheelNeedsPassword
  ) "Live ISO must set security.sudo-rs.wheelNeedsPassword = false"
)
