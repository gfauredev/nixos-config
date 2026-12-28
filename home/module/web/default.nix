{
  pkgs,
  pkgs-unstable,
  lib,
  config,
  ...
}:
let
  inherit (config.lib.sandbox) mkBrowser wrapFlags;

  # Vicinae browser link: allowlisting proxy socket (see launcher/vicinae) at the path the link expects
  vicinaeLink =
    sloth:
    lib.optional config.programs.vicinae.enable [
      (sloth.mkdir (sloth.concat' sloth.runtimeDir "/vicinae-browser"))
      (sloth.concat' sloth.runtimeDir "/vicinae")
    ];

  # Firefox reads it from the wrapper's MOZ_SYSTEM_DIR (store), as ~/.mozilla isn't in its sandbox
  vicinaeFirefoxHost =
    pkgs.writeTextDir "lib/mozilla/native-messaging-hosts/com.vicinae.vicinae.json"
      (
        builtins.toJSON {
          name = "com.vicinae.vicinae";
          description = "Vicinae Native Messaging Host";
          path = "${config.programs.vicinae.package}/libexec/vicinae/vicinae-browser-link";
          type = "stdio";
          allowed_extensions = [ "firefox@vicinae.com" ];
        }
      );

  firefox-sandboxed = mkBrowser (
    { sloth, ... }:
    {
      app.package = config.programs.firefox.finalPackage;
      flatpak.appId = "org.mozilla.firefox";
      dbus.policies = {
        "org.freedesktop.ScreenSaver" = "talk";
        "org.mpris.MediaPlayer2.firefox.*" = "own";
        "org.mozilla.firefox.*" = "own";
      };
      bubblewrap = {
        sockets = {
          pulse = true; # Audio output & mic: Firefox plays sound through the PulseAudio API (pipewire-pulse)
          pipewire = true; # PipeWire Camera Portal (no raw /dev/video*)
        };
        bind.ro = vicinaeLink sloth;
        bind.rw = [
          (sloth.mkdir (sloth.concat' sloth.xdgConfigHome "/mozilla"))
          (sloth.mkdir (sloth.concat' sloth.xdgCacheHome "/mozilla"))
          (sloth.mkdir (sloth.concat' sloth.runtimeDir "/firefox-tmp")) # See TMPDIR
        ];
        env = {
          MOZ_ENABLE_WAYLAND = "1";
          # Host-visible temp dir: files opened with external apps (e.g. PDFs) must have a host path for the
          # OpenFile portal; the sandbox's own /tmp is a private tmpfs
          TMPDIR = sloth.concat' sloth.runtimeDir "/firefox-tmp";
        };
      };
    }
  );

  chromiumPolicies = pkgs.writeText "chromium-policies.json" (
    builtins.toJSON (
      {
        AutofillAddressEnabled = false;
        AutofillCreditCardEnabled = false;
        BlockThirdPartyCookies = true;
        BookmarkBarEnabled = false;
        BrowserThemeColor = "#000000"; # Pitch-black OLED window chrome
        BuiltInDnsClientEnabled = false;
        DefaultBrowserSettingEnabled = false;
        DnsOverHttpsMode = "off"; # Use system-wide Blocky DoH resolver instead
        HttpsOnlyMode = "force_enabled";
        MetricsReportingEnabled = false;
        PasswordManagerEnabled = false;
        PrivacySandboxAdMeasurementEnabled = false;
        PrivacySandboxAdTopicsEnabled = false;
        PrivacySandboxPromptEnabled = false;
        PrivacySandboxSiteEnabledAdsEnabled = false;
        PromptForDownloadLocation = true; # Always prompt via XDG portal where to save
        SearchSuggestEnabled = false;
        WebRtcIPHandling = "default_public_interface_only"; # Prevent local/multi-homed WebRTC IP leaks
      }
      // import ./chromium-search.nix { inherit lib; } # Same search engines & shortcuts as Firefox
      // lib.optionalAttrs config.programs.sioyek.enable {
        AlwaysOpenPdfExternally = true; # No built-in PDFium viewer: download, then open with sioyek
      }
    )
  );

  # ungoogled-chromium can't reach the Web Store (nor auto-update), so policy installs don't work:
  # pin CRXs from chromium-extension.json (refresh with `chromium-extensions-update` in the devShell)
  chromiumExtensions = lib.mapAttrsToList (id: extension: {
    inherit id;
    inherit (extension) version;
    crxPath = pkgs.fetchurl {
      name = "${id}-${extension.version}.crx";
      inherit (extension) url hash;
    };
  }) (lib.importJSON ./chromium-extension.json);

  chromium-sandboxed = mkBrowser (
    { sloth, ... }:
    {
      app.package = wrapFlags pkgs.ungoogled-chromium [
        "--enable-features=WebRTCPipeWireCapturer"
        "--force-dark-mode"
      ];
      flatpak.appId = "io.github.ungoogled_software.ungoogled_chromium";
      dbus.policies = {
        "org.freedesktop.ScreenSaver" = "talk";
        "org.mpris.MediaPlayer2.chromium.*" = "own";
      };
      bubblewrap = {
        sockets = {
          pulse = true; # Audio output & mic: Chromium plays sound through the PulseAudio API (pipewire-pulse)
          pipewire = true; # PipeWire screen/camera capture (no raw /dev/video*)
        };
        bind.ro = [
          [
            "${chromiumPolicies}"
            "/etc/chromium/policies/managed/policies.json"
          ]
        ]
        ++ vicinaeLink sloth; # Vicinae writes its manifest to ~/.config/chromium/NativeMessagingHosts itself
        bind.rw = [
          (sloth.mkdir (sloth.concat' sloth.xdgConfigHome "/chromium"))
          (sloth.mkdir (sloth.concat' sloth.xdgCacheHome "/chromium"))
        ];
      };
    }
  );
in
{
  imports = [
    ./webapp.nix # Firefox Taskbar Tabs & Chromium PWA web apps
  ];

  options.browser =
    with lib;
    let
      inherit (types) str;
    in
    {
      command = mkOption {
        type = str;
        default = "firefox"; # Resolves via $PATH to hiPrio firefox-sandboxed (avoids stale store path in $BROWSER)
        description = "Main web browser command";
      };
      entry = mkOption {
        type = str;
        default = "firefox";
        description = "Main web browser desktop entry (without .desktop)";
      };
      alt = {
        command = mkOption {
          type = str;
          default = "chromium";
          description = "Alternative web browser command";
        };
        entry = mkOption {
          type = str;
          default = "chromium";
          description = "Alternative web browser desktop entry (without .desktop)";
        };
      };
    };

  config = {
    home = {
      packages = [
        # Override unwrapped programs.firefox.finalPackage in $PATH and share/applications with NixPak wrapper
        (lib.hiPrio firefox-sandboxed)
      ];
      sessionVariables.BROWSER = config.browser.command; # Set default web browser
    };

    programs = {
      firefox.enable = true; # Gecko web browser
      chromium = {
        enable = true; # Blink web browser
        package = chromium-sandboxed; # Sandboxed ungoogled-chromium
        extensions = chromiumExtensions; # Chromium versions of Firefox's installed extensions
      };
      firefox = {
        configPath = "${config.xdg.configHome}/mozilla/firefox"; # Seems hardcoded in Firefox
        # Wrapper's own native-messaging-hosts (MOZ_SYSTEM_DIR in the store), unlike nativeMessagingHosts (~/.mozilla)
        # Unstable for its FFmpeg 9.1, as mpv (see ../document.nix): with stable's 9.0.2, a web page's HEVC video could
        # corrupt memory when decoded by the GPU (CVE-2026-125202)
        package = pkgs-unstable.firefox.override {
          nativeMessagingHosts = lib.optional config.programs.vicinae.enable vicinaeFirefoxHost;
        };
        languagePacks = [
          "en-GB"
          "fr"
          "es-ES"
          "en-US"
        ]; # See https://mozilla.github.io/policy-templates
        policies = {
          AutofillAddressEnabled = false; # Use password manager extension instead
          AutofillCreditCardEnabled = false; # Use password manager extension instead
          BlockAboutAddons = false; # May be set to true when configured
          BlockAboutConfig = false; # May be set to true when finished config
          BlockAboutProfiles = false; # May be set to true when configured
          BlockAboutSupport = false; # May be set to true when configured
          DNSOverHTTPS.Enabled = false; # Use custom system-wide DNS config (Blocky…) instead
          DisableBuiltinPDFViewer = config.programs.sioyek.enable; # No pdf.js: PDFs go to sioyek
          Handlers = lib.optionalAttrs config.programs.sioyek.enable {
            mimeTypes."application/pdf" = {
              action = "saveToDisk"; # Prompt via FileChooser portal (matches Chromium AlwaysOpenPdfExternally)
              ask = false;
            };
          };
          DisableTelemetry = true;
          DisableFirefoxStudies = true;
          DisablePocket = true;
          HttpsOnlyMode = "force_enabled";
          EnableTrackingProtection = {
            Value = true;
            Locked = true;
            Cryptomining = true;
            Fingerprinting = true;
          };
          DisplayBookmarksToolbar = false;
          DisplayMenuBar = false;
          DontCheckDefaultBrowser = true;
          ExtensionSettings = {
            # Block all ad-hoc extension installs not explicitly declared below
            "*" = {
              installation_mode = "blocked";
            };
            "78272b6fa58f4a1abaac99321d503a20@proton.me" = {
              install_url = "https://addons.mozilla.org/firefox/downloads/latest/proton-pass/latest.xpi";
              # installation_mode = "force_installed";
              installation_mode = "normal_installed";
              private_browsing = true;
            };
            "uBlock0@raymondhill.net" = {
              install_url = "https://addons.mozilla.org/firefox/downloads/latest/ublock-origin/latest.xpi";
              # installation_mode = "force_installed";
              installation_mode = "normal_installed";
              private_browsing = true;
            };
            "harper@writewithharper.com" = {
              install_url = "https://addons.mozilla.org/firefox/downloads/latest/private-grammar-checker-harper/latest.xpi";
              installation_mode = "normal_installed";
              private_browsing = false;
            };
            "French-GC@grammalecte.net" = {
              install_url = "https://addons.mozilla.org/firefox/downloads/latest/grammalecte-fr/latest.xpi";
              installation_mode = "normal_installed";
              private_browsing = false;
            };
            "addon@darkreader.org" = {
              install_url = "https://addons.mozilla.org/firefox/downloads/latest/darkreader/latest.xpi";
              installation_mode = "normal_installed";
              private_browsing = false;
            };
            "firefox@vicinae.com" = {
              install_url = "https://addons.mozilla.org/firefox/downloads/latest/vicinae/latest.xpi";
              installation_mode = "normal_installed";
              private_browsing = false;
            };
            "simple-translate@sienori" = {
              install_url = "https://addons.mozilla.org/firefox/downloads/latest/simple-translate/latest.xpi";
              installation_mode = "normal_installed";
              private_browsing = false;
            };
            "{e58d3966-3d76-4cd9-8552-1582fbc800c1}" = {
              install_url = "https://addons.mozilla.org/firefox/downloads/latest/buster-captcha-solver/latest.xpi";
              installation_mode = "normal_installed";
              private_browsing = false;
            };
            "faststream@andrews" = {
              install_url = "https://addons.mozilla.org/firefox/downloads/latest/faststream/latest.xpi";
              installation_mode = "normal_installed";
              private_browsing = false;
            };
            "{5384767E-00D9-40E9-B72F-9CC39D655D6F}" = {
              install_url = "https://addons.mozilla.org/firefox/downloads/latest/epubreader/latest.xpi";
              installation_mode = "normal_installed";
              private_browsing = false;
            };
            "{26ef8318-6349-483c-affa-6c6db6d30517}" = {
              install_url = "https://addons.mozilla.org/firefox/downloads/latest/automa/latest.xpi";
              installation_mode = "normal_installed";
              private_browsing = false;
            };
            "languagetool-webextension@languagetool.org" = {
              install_url = "https://addons.mozilla.org/firefox/downloads/latest/languagetool/latest.xpi";
              installation_mode = "allowed";
              private_browsing = false;
            };
            "adnauseam@rednoise.org" = {
              install_url = "https://addons.mozilla.org/firefox/downloads/latest/adnauseam/latest.xpi";
              installation_mode = "allowed";
              private_browsing = false;
            };
            "firefoxpwa@filips.si" = {
              install_url = "https://addons.mozilla.org/firefox/downloads/latest/pwas-for-firefox/latest.xpi";
              installation_mode = "allowed";
              private_browsing = false;
            };
            "firefox-extension@deepl.com" = {
              install_url = "https://addons.mozilla.org/firefox/downloads/latest/deepl-translate/latest.xpi";
              installation_mode = "allowed";
              private_browsing = false;
            };
            "ATBC@EasonWong" = {
              install_url = "https://addons.mozilla.org/firefox/downloads/latest/adaptive-tab-bar-colour/latest.xpi";
              installation_mode = "allowed";
              private_browsing = false;
            };
          };
          ImportEnterpriseRoots = true;
          NoDefaultBookmarks = true;
          OfferToSaveLogins = false; # Use password manager extension instead
          OverrideFirstRunPage = "";
          PasswordManagerEnabled = false; # Use password manager extension instead
          PromptForDownloadLocation = true; # Always prompt via XDG FileChooser portal where to save
          ShowHomeButton = false;
          SkipTermsOfUse = true;
          StartDownloadsInTempDirectory = true; # Stage temp/opened downloads in host-visible TMPDIR, not sandbox ~/Downloads
          Preferences = {
            "browser.download.folderList" = 2;
            "browser.taskbarTabs.enabled" = true; # Enable Firefox Web Apps (Taskbar Tabs) on Linux
            # "browser.download.dir" = config.home.sessionVariables.XDG_DOWNLOAD_DIR;
            # "browser.download.lastDir" = config.home.sessionVariables.XDG_DOWNLOAD_DIR;
            "layout.css.prefers-color-scheme.content-override" = 0; # Prefer dark web content
            "ui.systemUsesDarkTheme" = 1; # Enforce dark Firefox UI
            "media.peerconnection.ice.default_address_only" = true; # Prevent WebRTC local/VPN IP leak
            "media.peerconnection.ice.no_host" = true;
            "media.peerconnection.ice.proxy_only_if_behind_proxy" = true;
            "media.webrtc.camera.allow-pipewire" = true; # Use PipeWire Camera Portal instead of raw /dev/video*
            "sidebar.revamp" = true;
            "sidebar.verticalTabs" = true;
            "sidebar.visibility" = "always-show";
            "sidebar.expandOnHover" = false; # Buggy
            "sidebar.notification.badge.aichat" = false;
            "sidebar.main.expanded" = true;
            "sidebar.animation.enabled" = false; # Too slow
          };
        };
        profiles.${config.user.name} = {
          id = 0;
          isDefault = true;
          containers = {
            perso = {
              id = 1;
              color = "blue";
              icon = "chill";
            };
            tech = {
              id = 2;
              color = "purple";
              icon = "briefcase";
            };
            music = {
              id = 3;
              color = "yellow";
              icon = "circle";
            };
            bank = {
              color = "green";
              icon = "dollar";
              id = 4;
            };
            shop = {
              color = "pink";
              icon = "cart";
              id = 5;
            };
            discord = {
              id = 6;
              color = "purple";
              icon = "circle";
            };
            fluxer = {
              id = 7;
              color = "turquoise";
              icon = "circle";
            };
            whatsapp = {
              id = 8;
              color = "green";
              icon = "circle";
            };
            teams = {
              id = 9;
              color = "blue";
              icon = "briefcase";
            };
          };
          containersForce = true; # Forces overrides containers config
          search = {
            force = true; # Forces overrides search config
            engines = import ./search.nix;
            default = "ecosia"; # Ecosia
            privateDefault = "ddg"; # DuckDuckGo
            order = [
              "Tabs" # Builtin
              "Bookmarks" # Builtin
              "History" # Builtin
              "Actions" # Builtin
              "wikipedia" # Wikipedia (en), builtin
              "wikipedia-fr"
              "youtube"
              "nixwiki"
              "archwiki"
              "ddg" # DuckDuckGo # Builtin
              "openstreetmaps"
              "nixpackages"
              "nixoptions"
            ];
          };
          settings = {
            "toolkit.legacyUserProfileCustomizations.stylesheets" = true; # Allow custom styles
            # Always use the XDG FileChooser portal: the sandbox only gets the chosen file (document portal)
            "widget.use-xdg-desktop-portal.file-picker" = 1;
            "browser.translations.neverTranslateLanguages" = "en,fr,es";
            "services.sync.declinedEngines" = "passwords,addresses,creditcards";
            "extensions.activeThemeID" = "firefox-compact-dark@mozilla.org";
          };
        };
      };
    };
  };
}
