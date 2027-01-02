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
  ++ check (
    (c.programs.firefox.policies.DisableTelemetry or false) == true
    && (c.programs.firefox.policies.DisableFirefoxStudies or false) == true
    && (c.programs.firefox.policies.DisablePocket or false) == true
  ) "Firefox must disable telemetry, studies, and Pocket"
  ++ check (
    (c.programs.firefox.policies.DNSOverHTTPS.Enabled or true) == false
  ) "Firefox must disable built-in DoH so DNS goes through system Blocky"
  ++ check (
    (c.programs.firefox.policies.PasswordManagerEnabled or true) == false
    && (c.programs.firefox.policies.OfferToSaveLogins or true) == false
  ) "Firefox must disable its built-in password manager"
)
++ lib.optionals (c.programs.hyprlock.enable or false) (
  check (
    (c.programs.hyprlock.settings.auth.fingerprint.enabled or false) == true
  ) "Hyprlock must enable native parallel fingerprint authentication"
)
++
  lib.optionals
    (
      (c.wayland.windowManager.hyprland.enable or false) || (c.wayland.windowManager.niri.enable or false)
    )
    (
      let
        socket = c.systemd.user.services.wayland-restricted-socket or { };
      in
      check (
        lib.any (lib.hasSuffix " wayland-sandbox") (lib.toList (socket.Service.ExecStart or [ ]))
        && lib.hasInfix "SANDBOX_WAYLAND_DISPLAY=wayland-sandbox" (c.xdg.configFile."uwsm/env".text or "")
        && !lib.any (env: lib.hasInfix "SANDBOX_WAYLAND_DISPLAY" (c.xdg.configFile.${env}.text or "")) [
          "uwsm/env-hyprland"
          "uwsm/env-niri"
        ]
      ) "sandboxed GUIs must use the restricted Wayland socket"
      ++ check (
        lib.elem "graphical-session.target" (socket.Install.WantedBy or [ ])
        && lib.elem "graphical-session.target" (lib.toList (socket.Unit.Before or [ ]))
      ) "the restricted Wayland socket must be ready before the apps of every graphical session"
    )
++ lib.optionals (c.wayland.windowManager.niri.enable or false) (
  let
    niri = c.wayland.windowManager.niri;
    inherit (c.systemd.user) services;
  in
  check (
    !niri.systemd.enable
  ) "Niri's units must come from NixOS: activations would restart its session"
  ++ check (
    services ? niri-lock-before-sleep && c.services.hypridle.enable
  ) "Niri sessions must be locked before sleep"
  ++ check (
    (niri.settings.input.keyboard.xkb.options or "")
    == (c.wayland.windowManager.hyprland.settings.config.input.kb_options or null)
  ) "Niri & Hyprland must share their keyboard options"
)
