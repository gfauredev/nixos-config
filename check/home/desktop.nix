{
  lib,
  c,
  check,
  ...
}: # Desktop look & feel consistency across toolkits and browsers
lib.optionals (c ? stylix && c.stylix.enable) (
  check ((c.gtk.theme.name or "") == "adw-gtk3-dark") "desktop GTK theme must be adw-gtk3-dark"
  ++ check (
    (c.dconf.settings."org/gnome/desktop/interface".color-scheme or "") == "prefer-dark"
  ) "desktop dconf color-scheme must be prefer-dark"
  ++ check (
    (c.qt.platformTheme.name or null) == "qtct"
  ) "desktop Qt platformTheme must be enabled (qtct)"
)
++ lib.optionals (c.programs.firefox.enable or false) (
  check (
    (c.programs.firefox.policies.Preferences."browser.taskbarTabs.enabled" or false) == true
  ) "Firefox Taskbar Tabs must be enabled"
  ++ check (
    (c.programs.firefox.policies.PromptForDownloadLocation or false) == true
  ) "Firefox must enforce PromptForDownloadLocation for sandboxed downloads"
  ++ check (
    (c.programs.firefox.policies.StartDownloadsInTempDirectory or false) == true
  ) "Firefox must enforce StartDownloadsInTempDirectory for host-visible TMPDIR"
)
++ lib.optionals (c.programs.hyprlock.enable or false) (
  check (
    (c.programs.hyprlock.settings.auth.fingerprint.enabled or false) == true
  ) "Hyprlock must enable native parallel fingerprint authentication"
)
