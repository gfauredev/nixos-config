{
  config,
  pkgs,
  pkgs-unstable,
  lib,
  ...
}: # Desktop GUI Home Manager layer (imported by PCs/laptops)
let
  # mkGui/mkCli sandboxes get no host loopback nor LAN (cannot reach Syncthing, ActivityWatch…)
  inherit (config.lib.sandbox)
    mkCli
    mkGui
    wrapFlags
    ;
  proton-drive-sandboxed = mkCli (
    { sloth, ... }:
    {
      # `auth login` opens the browser with xdg-open
      app.package = pkgs.symlinkJoin {
        inherit (pkgs-unstable.proton-drive-cli) name meta;
        paths = [ pkgs-unstable.proton-drive-cli ];
        nativeBuildInputs = [ pkgs.makeWrapper ];
        postBuild = "wrapProgram $out/bin/proton-drive --suffix PATH : ${
          lib.makeBinPath [ pkgs.xdg-utils ]
        }";
      };
      flatpak.appId = "me.proton.DriveCLI";
      dbus = {
        enable = true;
        policies = {
          # Use XDG Secret portal (per-app key via libsecret + /.flatpak-info) instead of unrestricted org.freedesktop.secrets
          "org.freedesktop.portal.Desktop" = "talk";
        };
      };
      bubblewrap.bind.rw = [
        (sloth.mkdir (sloth.concat' sloth.xdgConfigHome "/proton-drive"))
        (sloth.mkdir (sloth.concat' sloth.xdgDataHome "/proton-drive"))
        [
          (sloth.mkdir (sloth.concat' sloth.xdgDataHome "/proton-drive/keyrings"))
          (sloth.concat' sloth.xdgDataHome "/keyrings")
        ]
        (sloth.mkdir (sloth.concat' sloth.xdgCacheHome "/proton-drive"))
        (sloth.mkdir (sloth.concat' sloth.homeDir "/author"))
        (sloth.mkdir (sloth.concat' sloth.homeDir "/collect"))
        (sloth.mkdir (sloth.concat' sloth.homeDir "/shelve"))
      ];
    }
  );

  bottles-sandboxed = mkGui (
    { sloth, ... }:
    {
      app.package = pkgs.bottles;
      flatpak.appId = "com.usebottles.bottles";
      bubblewrap = {
        sockets = {
          x11 = true; # Wine uses XWayland
          pulse = true; # Wine's audio driver talks to the PulseAudio API (pipewire-pulse)
          pipewire = true;
        };
        env = {
          DISPLAY = sloth.envOr "DISPLAY" ":0";
          XAUTHORITY = sloth.envOr "XAUTHORITY" (sloth.concat' sloth.homeDir "/.Xauthority");
        };
        bind.rw = [
          (sloth.mkdir (sloth.concat' sloth.xdgDataHome "/bottles"))
          (sloth.mkdir (sloth.concat' sloth.xdgCacheHome "/bottles"))
        ];
      };
    }
  );

  signal-sandboxed = mkGui (
    { sloth, ... }:
    {
      # Keep Signal's SQLCipher key inside its isolated config dir (on LUKS2 FDE)
      # rather than granting unrestricted org.freedesktop.secrets access to GNOME Keyring
      app.package = wrapFlags pkgs.signal-desktop [ "--password-store=basic" ];
      flatpak.appId = "org.signal.Signal";
      bubblewrap = {
        sockets = {
          pulse = true; # Electron plays sound & records calls through the PulseAudio API (pipewire-pulse)
          pipewire = true;
        };
        bind.dev = [
          "/dev/video0"
          "/dev/video1"
          "/dev/video2"
          "/dev/video3"
        ];
        bind.rw = [
          (sloth.mkdir (sloth.concat' sloth.xdgConfigHome "/Signal"))
        ];
      };
    }
  );

  proton-pass-sandboxed = mkGui (
    { sloth, ... }:
    {
      # Proton Pass encrypts its vault with Proton account keys; avoid exposing full GNOME Keyring
      app.package = wrapFlags pkgs.proton-pass [ "--password-store=basic" ];
      flatpak.appId = "me.proton.Pass";
      bubblewrap.bind.rw = [
        (sloth.mkdir (sloth.concat' sloth.xdgConfigHome "/Proton Pass"))
        (sloth.mkdir (sloth.concat' sloth.xdgCacheHome "/Proton Pass"))
      ];
    }
  );

  proton-authenticator-sandboxed = mkGui (
    { sloth, ... }:
    {
      app.package = pkgs.proton-authenticator;
      flatpak.appId = "me.proton.Authenticator";
      # Never grant unrestricted org.freedesktop.secrets; keep vault/keyring isolated to this app's dirs
      bubblewrap.bind.rw = [
        (sloth.mkdir (sloth.concat' sloth.xdgConfigHome "/me.proton.authenticator"))
        (sloth.mkdir (sloth.concat' sloth.xdgDataHome "/me.proton.authenticator"))
        [
          (sloth.mkdir (sloth.concat' sloth.xdgDataHome "/me.proton.authenticator/keyrings"))
          (sloth.concat' sloth.xdgDataHome "/keyrings")
        ]
        (sloth.mkdir (sloth.concat' sloth.xdgCacheHome "/me.proton.authenticator"))
      ];
    }
  );
in
{
  imports = [
    ./. # Headless base home
    ./module/terminal # Terminal emulators
    ./module/remap # Ergonomy
    ./module/launcher # Quick keyboard launcher(s)
    ./module/backup-reminder.nix # Daily notification when the last backup is too old
  ];

  editor.commonPackages = with pkgs; [
    deno # Runtime for LSPs and formatters
    ltex-ls-plus # Text grammar checker LSP using embedded LanguageTool (Java, slow)
    marksman # Wikilinks, ToC generation…
    bash-language-server # Bash, shell script LSP
    openscad-lsp # Code based 3D CAD LSP
    rust-analyzer # For eventual Rust code in config
    tinymist # Typst LSP
    typstyle # Typst formatter
    vscode-langservers-extracted # HTML/CSS/JS(ON)
    yaml-language-server # YAML LSP
  ];

  xdg = {
    mime.enable = true;
    mimeApps.enable = true;
    mimeApps.defaultApplications =
      let
        video = "mpv";
        image = "swayimg";
        audio = "mpv";
      in
      {
        # Text & Code
        "text/plain" = "${config.editor.desktop}.desktop";
        "text/markdown" = "${config.editor.desktop}.desktop";
        # "inode/directory" = "${term}.desktop"; # Use broot ?
        # Document
        "application/msword" = "onlyoffice-desktopeditors.desktop";
        "application/vnd.openxmlformats-officedocument.wordprocessingml.document" =
          "onlyoffice-desktopeditors.desktop";
        "application/vnd.ms-excel" = "onlyoffice-desktopeditors.desktop";
        "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet" =
          "onlyoffice-desktopeditors.desktop";
        "application/vnd.ms-powerpoint" = "onlyoffice-desktopeditors.desktop";
        "application/vnd.openxmlformats-officedocument.presentationml.presentation" =
          "onlyoffice-desktopeditors.desktop";
        # Image
        "image/avif" = "${image}.desktop";
        "image/webp" = "${image}.desktop";
        "image/png" = "${image}.desktop";
        "image/jpeg" = "${image}.desktop";
        "image/bmp" = "${image}.desktop";
        "image/x-icon" = "${image}.desktop";
        "image/gif" = "${image}.desktop";
        # Audio
        "audio/flac" = "${audio}.desktop";
        "audio/ogg" = "${audio}.desktop";
        "audio/wav" = "${audio}.desktop";
        "audio/mpeg" = "${audio}.desktop";
        # Video
        "video/x-matroska" = "${video}.desktop";
        "video/mp4" = "${video}.desktop";
        "video/x-msvideo" = "${video}.desktop";
        # App Specific
        "application/x-colpkg" = "anki.desktop";
        "application/x-apkg" = "anki.desktop";
        "application/x-ankiaddon" = "anki.desktop";
      }
      // lib.optionalAttrs (config ? browser) {
        "application/pdf" = "${config.browser.entry}.desktop";
        "x-scheme-handler/https" = "${config.browser.entry}.desktop";
        "x-scheme-handler/http" = "${config.browser.entry}.desktop";
      }
      // lib.optionalAttrs config.programs.sioyek.enable {
        "application/pdf" = "sioyek.desktop"; # Sandboxed, see module/document.nix
      }
      // lib.optionalAttrs (config ? organization && config.organization.email.entry != null) {
        "x-scheme-handler/mailto" = "${config.organization.email.entry}.desktop";
      }
      // lib.optionalAttrs (config ? organization && config.organization.calendar.entry != null) {
        "x-scheme-handler/webcal" = "${config.organization.calendar.entry}.desktop";
        "x-scheme-handler/webcals" = "${config.organization.calendar.entry}.desktop";
        "application/x-extension-ics" = "${config.organization.calendar.entry}.desktop";
        "text/calendar" = "${config.organization.calendar.entry}.desktop";
      };
  };

  stylix = {
    enable = true; # Manage all things style & appearance
    polarity = "dark";
    # Based on Catppuccin Mocha, but with pitch black #000 background for OLED, https://catppuccin.com/palette
    base16Scheme = {
      base00 = "#000000"; # base00 = "#1e1e2e"; # pitch black, default background
      base01 = "#181825"; # mantle, alternate background
      base02 = "#313244"; # surface0, selection background
      base03 = "#45475a"; # surface1
      base04 = "#585b70"; # surface2, alternate text
      base05 = "#cdd6f4"; # text, default text
      base06 = "#f5e0dc"; # rosewater
      base07 = "#b4befe"; # lavender
      base08 = "#f38ba8"; # red, error
      base09 = "#fab387"; # peach, urgent
      base0A = "#f9e2af"; # yellow, warning
      base0B = "#a6e3a1"; # green
      base0C = "#94e2d5"; # teal
      base0D = "#89b4fa"; # blue
      base0E = "#cba6f7"; # mauve
      base0F = "#f2cdcd"; # flamingo
      # Added based on Helix’s Catppuccin Mocha theme
      base10 = "#f5c2e7"; # pink
      base11 = "#eba0ac"; # maroon
      base12 = "#89dceb"; # sky
      base13 = "#74c7ec"; # sapphire
      base14 = "#bac2de"; # subtext1
      base15 = "#a6adc8"; # subtext0
      base16 = "#9399b2"; # overlay2
      base17 = "#7f849c"; # overlay1
      base18 = "#6c7086"; # overlay0
      base19 = "#11111b"; # crust
      # Additional
      base1A = "#2a2b3c"; # cursorline
      base1B = "#b5a6a8"; # secondary_cursor
      base1C = "#878ec0"; # secondary_cursor_normal
      base1D = "#7ea87f"; # secondary_cursor_insert
    };
    cursor = {
      package = pkgs.bibata-cursors;
      name = "Bibata-Modern-Ice";
      size = 22;
    };
    targets = {
      # Disabled due to upstream base16 treesitter styling and Firefox profile recursion
      helix.enable = false;
      firefox.enable = false;
      # Upstream Stylix maps dark_1..5 to base05 (#cdd6f4, light), causing light-on-light widgets in GTK3/GTK4
      gtk.extraCss = ''
        @define-color dark_1 #45475a;
        @define-color dark_2 #313244;
        @define-color dark_3 #181825;
        @define-color dark_4 #11111b;
        @define-color dark_5 #000000;
        @define-color light_1 #ffffff;
        @define-color light_2 #cdd6f4;
        @define-color light_3 #bac2de;
        @define-color light_4 #a6adc8;
        @define-color light_5 #9399b2;

        /* No client-side shadow nor margin around GTK3 windows: on Xwayland (e.g. portal dialogs of X11
           apps, opened on X11 too) they show as a gap around the tiled window */
        decoration, decoration:backdrop {
          box-shadow: none;
          margin: 0;
        }
      '';
      # Stylix auto-disables qt on standalone HM (nixosConfig == null) for non-NixOS distros; safe on NixOS
      qt = {
        enable = true;
        standardDialogs = "xdgdesktopportal";
      };
    };
  };

  home.packages =
    with pkgs;
    [
      klick # Metronome
      cheese # Webcam capture
      adwaita-icon-theme # Icons for GTK
      android-tools # ADB and Fastboot
      android-file-transfer # Media Transfer Protocol (Android…)
      # Audio & media controls required by Wayland/Hyprland bindings on every PC
      playerctl
      qpwgraph # PipeWire router
      pwvucontrol # GUI PipeWire volume control
      bottles-sandboxed # Sandboxed wine management
    ] # Passwords & Secrets
    ++ [
      proton-pass-sandboxed # Sandboxed Proton password manager
      proton-authenticator-sandboxed # Sandboxed Proton 2FA
      proton-drive-sandboxed # Sandboxed Proton Drive CLI (uses XDG Secret portal, desktop-only)
    ] # Messaging & Social
    ++ [
      signal-sandboxed # Sandboxed secure messaging GUI
      signal-cli # Secure messaging CLI (JVM kept off headless servers)
    ];

  services = {
    dunst = {
      enable = true; # Notifications daemon
      settings.global = {
        timeout = "6s";
        origin = "bottom-right";
        offset = "0x-28"; # Lowered to align with status bar
        frame_width = 0; # No borders
        corner_radius = 12; # Rounded corners
      };
    };
    gpg-agent.pinentry.package = pkgs.pinentry-qt; # pkgs.pinentry-gnome3;
    playerctld.enable = true;
    mpris-proxy.enable = true;
  };

  programs = {
    git.settings.credential.helper = "${pkgs.gitFull}/bin/git-credential-libsecret";
    # Fix low-contrast / same-lightness Stylix broot skin entries (e.g. light text on #a6e3a1 green, dark gray on #181825)
    broot.settings.skin =
      let
        c = config.stylix.base16Scheme;
      in
      {
        help_code = lib.mkForce "${c.base05} ${c.base02}";
        hex_ascii_graphic = lib.mkForce "${c.base15} ${c.base00}";
        mode_command_mark = lib.mkForce "${c.base00} ${c.base08} Bold";
        parent = lib.mkForce "${c.base15} ${c.base00}";
        preview_match = lib.mkForce "${c.base00} ${c.base0B} Bold";
        pruning = lib.mkForce "${c.base15} ${c.base00} Italic";
        scrollbar_thumb = lib.mkForce "${c.base15} ${c.base00}";
        status_error = lib.mkForce "${c.base08} ${c.base01} Bold";
        status_normal = lib.mkForce "${c.base05} ${c.base01}";
      };
  };

  dconf.settings."org/gnome/desktop/interface" = {
    color-scheme = lib.mkForce "prefer-dark";
    gtk-theme = lib.mkForce "adw-gtk3-dark";
  };

  gtk = {
    enable = true; # Remove this from $HOME
    theme.name = lib.mkForce "adw-gtk3-dark"; # Use actual dark variant of adw-gtk3
    gtk2.configLocation = "${config.xdg.configHome}/gtk-2.0/settings";
    gtk2.extraConfig = "gtk-application-prefer-dark-theme = 1";
    gtk3.extraConfig.gtk-application-prefer-dark-theme = true;
    gtk4.extraConfig.gtk-application-prefer-dark-theme = true;
  };
  qt.enable = true;
}
