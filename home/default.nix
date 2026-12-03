{
  config,
  pkgs,
  pkgs-unstable,
  lib,
  ...
}:
{
  programs.home-manager.enable = true; # MANDATORY
  news.display = "notify"; # Notify for new home manager options
  manual = {
    html.enable = false;
    json.enable = false;
    manpages.enable = true;
  };

  imports = [
    ./options.nix # Homes default options
    ./module/sandbox.nix # NixPak bubblewrap sandboxing helpers
    ./module/shell # Interactive POSIX shell(s)
    ./module/terminal # Terminal emulators
    ./module/editor # CLI and GUI text editors
    ./module/remap # Ergonomy
    ./module/launcher # Quick keyboard launcher(s)
  ];

  home = {
    username = config.user.name;
    homeDirectory = config.user.home;
    sessionVariables = {
      XDG_DESKTOP_DIR = config.user.home;
      XDG_DOCUMENTS_DIR = "${config.user.home}/collect";
      XDG_MUSIC_DIR = "${config.user.home}/collect";
      XDG_PICTURES_DIR = "${config.user.home}/image";
      XDG_VIDEOS_DIR = "${config.user.home}/image";
      XDG_DOWNLOAD_DIR = "${config.user.home}"; # Consider ephemeral (RAM-backed) dir
      XDG_PUBLICSHARE_DIR = "${config.user.home}";
      CARAPACE_BRIDGES = "fish,bash";
    };
    enableNixpkgsReleaseCheck = true; # May become annoying around releases
  };

  xdg = {
    enable = true;
    userDirs = {
      enable = true;
      createDirectories = false;
      setSessionVariables = false; # Already set in home.sessionVariables
      desktop = config.user.home;
      documents = "${config.user.home}/collect";
      music = "${config.user.home}/collect";
      pictures = "${config.user.home}/image";
      videos = "${config.user.home}/image";
      download = config.user.home;
      publicShare = config.user.home;
    };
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
      // lib.optionalAttrs (config ? organization && config.organization.email.entry != null) {
        "x-scheme-handler/mailto" = "${config.organization.email.entry}.desktop";
      }
      // lib.optionalAttrs (config ? organization && config.organization.calendar.entry != null) {
        "x-scheme-handler/webcal" = "${config.organization.calendar.entry}.desktop";
        "x-scheme-handler/webcals" = "${config.organization.calendar.entry}.desktop";
        "application/x-extension-ics" = "${config.organization.calendar.entry}.desktop";
        "text/calendar" = "${config.organization.calendar.entry}.desktop";
      };
    configFile = {
      "ltex/fr.dict".source = config.lib.file.mkOutOfStoreSymlink "${config.location}/dict/fr";
      "ltex/en-GB.dict".source = config.lib.file.mkOutOfStoreSymlink "${config.location}/dict/en";
      "ltex/en-US.dict".source = config.lib.file.mkOutOfStoreSymlink "${config.location}/dict/en";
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
    # Disabled due to upstream base16 treesitter styling and Firefox profile recursion
    targets.helix.enable = false;
    targets.firefox.enable = false;
  };

  home.packages =
    let
      inherit (config.lib.sandbox) mkGui;
      bottles-sandboxed = mkGui (
        { sloth, ... }:
        {
          app.package = pkgs.bottles;
          flatpak.appId = "com.usebottles.bottles";
          bubblewrap = {
            shareIpc = true;
            sockets.x11 = true; # Wine uses XWayland
            bind.rw = [
              (sloth.mkdir (sloth.concat' sloth.xdgDataHome "/bottles"))
              (sloth.mkdir (sloth.concat' sloth.xdgCacheHome "/bottles"))
            ];
          };
        }
      );
      localsend-sandboxed = mkGui (
        { sloth, ... }:
        {
          app.package = pkgs.localsend;
          flatpak.appId = "org.localsend.localsend_app";
          bubblewrap.bind.rw = [
            (sloth.mkdir (sloth.concat' sloth.xdgDataHome "/org.localsend.localsend_app"))
            (sloth.mkdir (sloth.concat' sloth.homeDir "/collect"))
          ];
        }
      );
      signal-sandboxed = mkGui (
        { sloth, ... }:
        {
          app.package = pkgs-unstable.signal-desktop;
          flatpak.appId = "org.signal.Signal";
          # TODO Ensure it cannot read other secrets than its own
          dbus.policies."org.freedesktop.secrets" = "talk"; # Unlock Signal DB key via GNOME Keyring
          bubblewrap = {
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
    in
    with pkgs;
    [
      klick # Metronome
      cheese # Webcam capture
      pre-commit # Git hook manager
      fuc # Perf cpz rmz
      scc # Better alternative to cloc for counting lines of code
      adwaita-icon-theme # Icons for GTK
      nixpkgs-review # Quickly review pull requests to nixpkgs
      watchexec # Run command when file changes
      hyperfine # Benchmark commands
      commitlint-rs # Be consistent in commit messages
      android-tools # ADB and Fastboot
      worktrunk # Git worktree management
      bottles-sandboxed # Sandboxed wine management
      # kalker # Calculator
    ] # Passwords & Secrets
    ++ [
      pkgs-unstable.proton-pass # Proton password manager
      pkgs-unstable.proton-authenticator # Proton 2FA
      gitleaks # Discover secrets in Git repo (wired in .pre-commit-config.yaml)
      git-filter-repo # Quickly rewrite history
    ] # Storage & Backup & Encryption
    ++ [
      restic # Efficient backup tool
      rustic # Restic compatible pure Rust backup tool TEST me
      testdisk # Recover deleted files
      exfatprogs # Tools for exfat FS
      smartmontools # Monitor health of drives
      android-file-transfer # Media Transfer Protocol (Android…)
      (pkgs.callPackage ./module/proton-drive.nix { })
      imagemagick # CLI image edition
      mediainfo # info about audio or video
      exiftool # Edit EXIF
      pkgs-unstable._7zz-rar
      localsend-sandboxed # Sandboxed LAN file sharing
      samba
      libguestfs-with-appliance
    ] # Messaging & Social
    ++ [
      pkgs-unstable.signal-cli # Secure messaging
      signal-sandboxed # Sandboxed secure messaging GUI
      pkgs-unstable.fluxer-bin # Discord FLOSS alternative TODO sandbox
      # pkgs-unstable.discord TODO sandbox, allow unfree
      # pkgs-unstable.whatsapp-electron TODO sandbox, allow unfree
      # pkgs-unstable.teams-for-linux TODO sandbox, allow unfree
    ];

  services = {
    home-manager.autoExpire = {
      enable = true;
      frequency = "weekly";
      timestamp = "-7 days";
      store.cleanup = false; # System nix.gc sweeps expired HM roots in a single weekly pass
    };
    dunst.enable = true; # Notifications daemon
    gpg-agent.enable = true; # Keeps gpg key loaded
    dunst.settings.global = {
      timeout = "6s";
      origin = "bottom-right";
      offset = "0x-28"; # Lowered to align with status bar
      frame_width = 0; # No borders
      corner_radius = 12; # Rounded corners
    };
    gpg-agent.pinentry.package = pkgs.pinentry-qt; # pkgs.pinentry-gnome3;
  };

  programs = {
    git.enable = true; # MANDATORY
    direnv.enable = true; # Auto load nix shell when cd
    gpg.enable = true; # Useful cryptography tool
    jujutsu.enable = true; # Git compatible simpler VCS
    mergiraf.enable = true; # Smart Git merge tool
    rclone.enable = true; # Backup using cloud services
    delta.enable = true; # Better diff view (integrates with Git)
    # radicle.enable = true; # Decentralized code collaboration
    password-store.enable = true;
    mergiraf = {
      enableGitIntegration = true;
      enableJujutsuIntegration = true;
    };
    git = {
      package = pkgs.gitFull; # Includes git-credential-libsecret from binary cache (no local rebuild)
      lfs.enable = true;
      ignores = [
        "*.ignore"
        "*.ignore.*"
      ];
      settings = {
        user.email = config.user.email;
        user.name = config.user.description;
        init.defaultBranch = "main";
        fetch = {
          prune = true;
          pruneTags = true;
          fsckObjects = true;
        };
        pull.rebase = true;
        receive.fsckObjects = true;
        push.autoSetupRemote = true;
        push.followTags = true;
        transfer.fsckObjects = true;
        lfs.locksverify = true;
        diff = {
          algorithm = "histogram";
          colorMoved = "plain";
          mnemonicPrefix = true;
        };
        submodule = {
          recurse = true;
          fetchjobs = 8;
        };
        credential.helper = "${pkgs.gitFull}/bin/git-credential-libsecret";
        url."git@gitlab.com:gfauredev/".pushInsteadOf = "https://gitlab.com/gfauredev/";
        merge.conflictStyle = lib.mkForce "zdiff3";
      };
      settings.alias = {
        lg = "log --graph --abbrev-commit --decorate --format=format:'%C(bold blue)%h%C(reset) - %C(bold green)(%ar)%C(reset) %C(white)%s%C(reset) %C(dim white)- %an%C(reset)%C(bold yellow)%d%C(reset)' --all";
      };
    };
    delta = {
      enableGitIntegration = true;
      options.navigate = true;
    };
    jujutsu.settings.user = {
      name = config.user.description;
      email = config.user.email;
    };
    direnv.nix-direnv.enable = true;
    password-store.settings.PASSWORD_STORE_DIR = "${config.xdg.dataHome}/password-store";
  };

  gtk = {
    enable = true; # Remove this from $HOME
    gtk2.configLocation = "${config.xdg.configHome}/gtk-2.0/settings";
    gtk2.extraConfig = "gtk-application-prefer-dark-theme = 1";
    gtk3.extraConfig.gtk-application-prefer-dark-theme = true;
    gtk4.extraConfig.gtk-application-prefer-dark-theme = true;
  };
  qt.enable = true;
}
