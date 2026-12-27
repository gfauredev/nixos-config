{
  lib,
  c,
  check,
  ...
}: # User services: network-gated sync, activity tracking, and loopback-only exposure
lib.optionals (c.services.syncthing.enable && c.services.syncthing.settings != { }) (
  check (
    (c.systemd.user.services.syncthing.Install.WantedBy or [ ]) == [ ]
  ) "syncthing.service must not auto-start on default.target"
  ++ check (
    (c.systemd.user.services.syncthing-init.Install.WantedBy or [ ]) == [ "syncthing.service" ]
  ) "syncthing-init.service must only be wanted by syncthing.service"
  ++ check (lib.all (f: builtins.elem "(?d)node_modules" (f.ignorePatterns or [ ])) (
    lib.attrValues (c.services.syncthing.settings.folders or { })
  )) "Syncthing folders must declare ignore patterns excluding node_modules"
  ++ lib.optionals (c.services.syncthing.guiCredentials != null && c.secrets.sopsFile != null) (
    check (builtins.elem "sops-nix.service" (
      c.systemd.user.services.syncthing-init.Unit.After or [ ]
    )) "syncthing-init must wait for sops-nix to decrypt the GUI password"
  )
)
++ lib.optionals (c.services.activitywatch.enable && c.services.activitywatch.watchers ? awatcher) (
  check (
    (c.systemd.user.services.activitywatch-watcher-awatcher.Install.WantedBy or [ ]) == [
      "graphical-session.target"
    ]
  ) "activitywatch-watcher-awatcher.service must be wanted by graphical-session.target"
  ++ check (
    c.xdg.configFile ? "awatcher/config.toml"
  ) "awatcher config must be written to ~/.config/awatcher/config.toml"
)
# Sandboxes (except browsers) only lose host *loopback*: host-local services must never listen elsewhere
++ lib.optionals c.services.syncthing.enable (
  check (
    let
      addr = c.services.syncthing.guiAddress;
    in
    lib.hasPrefix "/" addr || lib.hasPrefix "127.0.0.1:" addr || lib.hasPrefix "[::1]:" addr
  ) "Syncthing GUI/REST must listen on loopback or a Unix socket"
)
++ lib.optionals c.services.activitywatch.enable (
  check (builtins.elem (c.services.activitywatch.settings.address or "") [
    "127.0.0.1"
    "::1"
  ]) "ActivityWatch server must listen on loopback only"
)
++ lib.optionals ((c.secrets.sopsFile or null) != null) (
  check (
    (c.sops.age.keyFile or "") == "${c.xdg.configHome}/sops/age/keys.txt"
  ) "Home sops-nix must use per-user age key (${c.xdg.configHome}/sops/age/keys.txt)"
  ++ lib.optionals (c.secrets.radicle.enable or false) (
    check (
      c.sops.secrets ? "radicle/key" && c.sops.secrets ? "radicle/pub"
    ) "secrets.radicle.enable must declare radicle/key and radicle/pub sops secrets"
  )
)
++ lib.optionals (c ? sync && c.sync ? exclude) (
  check
    (lib.all (k: !(c.sync.exclude ? ${k})) [
      ".config"
      "sops"
      "age"
      "keys.txt"
      ".ssh"
    ])
    "sync.exclude must never exclude critical key/config directories (.config, sops, age, keys.txt, .ssh)"
)
