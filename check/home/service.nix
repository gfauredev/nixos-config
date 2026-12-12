{
  lib,
  c,
  check,
  ...
}: # User services: start conditions of network-gated sync and activity tracking
lib.optionals (c.services.syncthing.enable && c.services.syncthing.settings != { }) (
  check (
    (c.systemd.user.services.syncthing.Install.WantedBy or [ ]) == [ ]
  ) "syncthing.service must not auto-start on default.target"
  ++ check (
    (c.systemd.user.services.syncthing-init.Install.WantedBy or [ ]) == [ "syncthing.service" ]
  ) "syncthing-init.service must only be wanted by syncthing.service"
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
