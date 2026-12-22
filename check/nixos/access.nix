{
  lib,
  c,
  check,
  isLive,
  ...
}: # Accounts, privilege escalation, SOPS secret isolation and boot-time tampering
check (!c.users.mutableUsers) "users.mutableUsers must be false"
++ check (
  c.security.sudo-rs.enable && !c.security.sudo.enable
) "security.sudo-rs must replace legacy security.sudo"
++ check (
  lib.getName c.users.defaultUserShell == "dash"
) "users.defaultUserShell must be dash (reduced attack surface)"
++ check (
  !c.programs.fuse.userAllowOther
) "programs.fuse.userAllowOther must stay false (lets any user expose FUSE mounts to root)"
++ lib.optionals (!isLive) (
  check c.security.sudo-rs.execWheelOnly "security.sudo-rs.execWheelOnly must be true"
  ++ check (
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
    ++ check (
      (c.services.openssh.settings.KbdInteractiveAuthentication or true) == false
      && (c.services.openssh.settings.PermitEmptyPasswords or true) == false
      && (c.services.openssh.settings.X11Forwarding or true) == false
      && (c.services.openssh.settings.AllowAgentForwarding or true) == false
    ) "SSH must disable keyboard-interactive, empty passwords, X11 and agent forwarding"
    ++ lib.optionals c.isServer (
      check (
        c.networking.nftables.tables ? ssh-ratelimit
      ) "Server with OpenSSH enabled must configure nftables ssh-ratelimit table"
    )
  )
  ++ lib.optionals (c.secrets.sopsFile != null) (
    check (
      (c.sops.age.sshKeyPaths or [ "x" ]) == [ ]
    ) "sops.age.sshKeyPaths must stay empty (use standalone host age key)"
    ++ lib.optionals (c.filesystem.impermanence.enable or false) (
      check (lib.hasPrefix "${c.filesystem.impermanence.persistPath}/var/lib/sops-nix/" (toString c.sops.age.keyFile)) "sops.age.keyFile must live under persistPath when impermanence is enabled"
    )
    ++ check (lib.all
      (
        s:
        builtins.elem (s.mode or "0400") [
          "0400"
          "0440"
        ]
      )
      (lib.attrValues (c.sops.secrets or { }))
    ) "sops.secrets must never be world-readable (mode 0400 or 0440)"
    ++ check (lib.all
      (
        u:
        let
          usr = c.users.users.${u};
        in
        (usr.hashedPasswordFile or null) != null
        && (usr.hashedPassword or null) == null
        && (usr.password or null) == null
      )
      (builtins.attrNames c.user-def.users)
    ) "users under sops must use hashedPasswordFile and never store password hashes in /nix/store"
  )
  ++ lib.optionals (c.services.fprintd.enable or false) (
    check (c.security.pam.services.sudo.fprintAuth or false
    ) "sudo PAM service must enable fprintAuth when fprintd is enabled"
    ++ check (c.security.pam.services.sudo-i.fprintAuth or false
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
