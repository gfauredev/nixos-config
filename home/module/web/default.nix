{
  pkgs,
  lib,
  config,
  ...
}:
let
  inherit (config.lib.sandbox) mkGui;

  firefox-sandboxed = mkGui (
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
        bind.dev = [
          "/dev/video0"
          "/dev/video1"
          "/dev/video2"
          "/dev/video3"
        ];
        bind.rw = [
          (sloth.mkdir (sloth.concat' sloth.xdgConfigHome "/mozilla"))
          (sloth.mkdir (sloth.concat' sloth.xdgCacheHome "/mozilla"))
        ];
        env.MOZ_ENABLE_WAYLAND = "1";
      };
    }
  );

  chromium-sandboxed = mkGui (
    { sloth, ... }:
    {
      app.package = pkgs.ungoogled-chromium;
      flatpak.appId = "io.github.ungoogled_software.ungoogled_chromium";
      dbus.policies = {
        "org.freedesktop.ScreenSaver" = "talk";
        "org.mpris.MediaPlayer2.chromium.*" = "own";
      };
      bubblewrap = {
        bind.dev = [
          "/dev/video0"
          "/dev/video1"
          "/dev/video2"
          "/dev/video3"
        ];
        bind.rw = [
          (sloth.mkdir (sloth.concat' sloth.xdgConfigHome "/chromium"))
          (sloth.mkdir (sloth.concat' sloth.xdgCacheHome "/chromium"))
        ];
      };
    }
  );
in
{
  options.browser =
    with lib;
    let
      inherit (types) str;
    in
    {
      command = mkOption {
        type = str;
        default = lib.getExe firefox-sandboxed;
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
          default = lib.getExe config.programs.chromium.package;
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
      chromium.enable = true; # Blink web browser
      chromium.package = chromium-sandboxed; # Sandboxed ungoogled-chromium
      firefox = {
        configPath = "${config.xdg.configHome}/mozilla/firefox"; # Seems hardcoded in Firefox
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
            "78272b6fa58f4a1abaac99321d503a20@proton.me" = {
              install_url = "https://addons.mozilla.org/firefox/downloads/latest/proton-pass/latest.xpi";
              installation_mode = "force_installed";
              private_browsing = true;
            };
            "uBlock0@raymondhill.net" = {
              install_url = "https://addons.mozilla.org/firefox/downloads/latest/ublock-origin/latest.xpi";
              installation_mode = "force_installed";
              private_browsing = true;
            };
            "harper@writewithharper.com" = {
              install_url = "https://addons.mozilla.org/firefox/downloads/latest/private-grammar-checker-harper/latest.xpi";
              installation_mode = "normal_installed";
              private_browsing = true;
            };
            "French-GC@grammalecte.net" = {
              install_url = "https://addons.mozilla.org/firefox/downloads/latest/grammalecte-fr/latest.xpi";
              installation_mode = "normal_installed";
              private_browsing = true;
            };
            "addon@darkreader.org" = {
              install_url = "https://addons.mozilla.org/firefox/downloads/latest/darkreader/latest.xpi";
              installation_mode = "normal_installed";
              private_browsing = true;
            };
            "firefox@vicinae.com" = {
              install_url = "https://addons.mozilla.org/firefox/downloads/latest/vicinae/latest.xpi";
              installation_mode = "normal_installed";
              private_browsing = true;
            };
            "simple-translate@sienori" = {
              install_url = "https://addons.mozilla.org/firefox/downloads/latest/simple-translate/latest.xpi";
              installation_mode = "normal_installed";
              private_browsing = true;
            };
            "{e58d3966-3d76-4cd9-8552-1582fbc800c1}" = {
              install_url = "https://addons.mozilla.org/firefox/downloads/latest/buster-captcha-solver/latest.xpi";
              installation_mode = "normal_installed";
              private_browsing = true;
            };
            "faststream@andrews" = {
              install_url = "https://addons.mozilla.org/firefox/downloads/latest/faststream/latest.xpi";
              installation_mode = "normal_installed";
              private_browsing = true;
            };
            "{5384767E-00D9-40E9-B72F-9CC39D655D6F}" = {
              install_url = "https://addons.mozilla.org/firefox/downloads/latest/epubreader/latest.xpi";
              installation_mode = "normal_installed";
              private_browsing = true;
            };
            "{26ef8318-6349-483c-affa-6c6db6d30517}" = {
              install_url = "https://addons.mozilla.org/firefox/downloads/latest/automa/latest.xpi";
              installation_mode = "normal_installed";
              private_browsing = true;
            };
            "languagetool-webextension@languagetool.org" = {
              install_url = "https://addons.mozilla.org/firefox/downloads/latest/languagetool/latest.xpi";
              installation_mode = "allowed";
              private_browsing = false;
            };
            "adnauseam@rednoise.org" = {
              install_url = "https://addons.mozilla.org/firefox/downloads/latest/adnauseam/latest.xpi";
              installation_mode = "allowed";
              private_browsing = true;
            };
            "firefoxpwa@filips.si" = {
              install_url = "https://addons.mozilla.org/firefox/downloads/latest/pwas-for-firefox/latest.xpi";
              installation_mode = "allowed";
              private_browsing = true;
            };
            "firefox-extension@deepl.com" = {
              install_url = "https://addons.mozilla.org/firefox/downloads/latest/deepl-translate/latest.xpi";
              installation_mode = "allowed";
              private_browsing = true;
            };
            "ATBC@EasonWong" = {
              install_url = "https://addons.mozilla.org/firefox/downloads/latest/adaptive-tab-bar-colour/latest.xpi";
              installation_mode = "allowed";
              private_browsing = true;
            };
          };
          ImportEnterpriseRoots = true;
          NoDefaultBookmarks = true;
          OfferToSaveLogins = false; # Use password manager extension instead
          OverrideFirstRunPage = "";
          PasswordManagerEnabled = false; # Use password manager extension instead
          ShowHomeButton = false;
          SkipTermsOfUse = true;
          Preferences = {
            "browser.download.folderList" = 2;
            "browser.download.useDownloadDir" = false; # Always prompt where to save
            # "browser.download.dir" = config.home.sessionVariables.XDG_DOWNLOAD_DIR;
            # "browser.download.lastDir" = config.home.sessionVariables.XDG_DOWNLOAD_DIR;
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
            "browser.translations.neverTranslateLanguages" = "en,fr,es";
            "services.sync.declinedEngines" = "passwords,addresses,creditcards";
            "extensions.activeThemeID" = "firefox-compact-dark@mozilla.org";
          };
        };
      };
    };
  };
}
