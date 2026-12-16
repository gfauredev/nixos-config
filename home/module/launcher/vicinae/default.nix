{
  pkgs,
  pkgs-unstable,
  vicinae-extensions,
  config,
  lib,
  ...
}:
let
  indexedDirs = map (dir: "${config.user.home}/${dir}") [
    "author"
    "collect"
    "image"
  ];
  # Roots to exclude names from: indexed directories and the Syncthing folders inside them (image/camera…)
  indexExcludeRoots = lib.unique (
    indexedDirs
    ++ lib.filter (path: lib.any (dir: lib.hasPrefix "${dir}/" path) indexedDirs) (
      lib.mapAttrsToList (_: folder: folder.path) config.services.syncthing.settings.folders
    )
  );
  # Excluded at the root of each of those
  indexExcludedNames = [
    ".Trash-${toString config.user.uid}"
    ".stfolder"
    ".stglobalignore"
    ".stglobalignore-small"
    ".stignore"
    ".stversions"
    ".ventoyignore"
  ];
  searchEngines = import ../../web/search.nix;
  additionalSearchEngines = import ../../web/search-more.nix;
  validEngines = lib.filterAttrs (_: v: v ? urls) searchEngines // additionalSearchEngines;
  getDomain =
    url:
    let
      m = builtins.match "^https?://([^/]+).*$" url;
    in
    if m != null then builtins.head m else "localhost";
  buildUrl =
    {
      template,
      params ? [ ],
    }:
    let
      queryString = builtins.concatStringsSep "&" (
        map (
          p: "${p.name}=${builtins.replaceStrings [ "{searchTerms}" ] [ "{argument}" ] (toString p.value)}"
        ) params
      );
    in
    if params == [ ] then
      builtins.replaceStrings [ "{searchTerms}" ] [ "{argument}" ] template
    else
      template + (if builtins.match ".*\\?.*" template != null then "&" else "?") + queryString;
  shortcutsList = lib.mapAttrsToList (
    id: engine:
    {
      id = "sct-${id}";
      name = engine.name or id;
      icon = "icon://favicon/${getDomain (builtins.head engine.urls).template}?fallback=icon://omnicast/image?fill%3Dprimary-text";
      url = buildUrl (builtins.head engine.urls);
      # openCount = 0; createdAt = 0; updatedAt = 0; lastUsedAt = 0;
    }
    // lib.optionalAttrs (config ? browser) {
      app = "${config.browser.entry}.desktop";
    }
  ) validEngines;
  shortcutAliases = lib.mapAttrs' (
    id: engine:
    lib.nameValuePair "sct-${id}" {
      alias = (builtins.head engine.definedAliases) + " ";
    }
  ) validEngines;
in
{
  programs.vicinae = {
    enable = true;
    package = pkgs-unstable.vicinae;

    extensions =
      let
        vicinae-store = vicinae-extensions;
      in
      [
        (
          (config.lib.vicinae.mkExtension {
            name = "bluetooth";
            npmDepsHash = "sha256-F/vURwdEPwzZwlS4j0lGV8aN7VDGmdiV+WCy2vXN2Eo=";
            src = vicinae-store + "/extensions/bluetooth";
          }).overrideAttrs
            (oldAttrs: {
              preBuild = (oldAttrs.preBuild or "") + ''
                echo "Patching node_modules for missing debug dependency..."
                mkdir -p node_modules/debug
                echo 'module.exports = function() { return function() {}; };' > node_modules/debug/index.js
                echo '{"name": "debug", "version": "9.9.9", "main": "index.js"}' > node_modules/debug/package.json
              '';
            })
        )
        (config.lib.vicinae.mkExtension {
          name = "process-manager";
          npmDepsHash = "sha256-qHDcvlh4pIZaMdvrRy0il5ItVI7dh4HBXRTYXjI51/s=";
          src = vicinae-store + "/extensions/process-manager";
        })
        (config.lib.vicinae.mkExtension {
          name = "wifi-commander";
          npmDepsHash = "sha256-jwqICwIlJPRV3UdFBtA5ltjR8dImPFtsOqda1MqPMY4=";
          src = vicinae-store + "/extensions/wifi-commander";
        })
        (config.lib.vicinae.mkExtension {
          name = "systemd";
          npmDepsHash = "sha256-g7A5sImj9GRMpn4q8aovgTw3wyHDiDglZilE0qYXlZM=";
          src = vicinae-store + "/extensions/systemd";
        })
        (config.lib.vicinae.mkExtension {
          name = "it-tools";
          npmDepsHash = "sha256-Z621hregr+twor+4idzIf/d9F7R5DPu5/vlAXOnt/c0=";
          src = vicinae-store + "/extensions/it-tools";
        })
        (config.lib.vicinae.mkExtension {
          name = "hypr-keybinds";
          npmDepsHash = "sha256-luKBk70eXXq/U4lk3FmlRNyOFHKo5Zqm3pjOdOk4ESc=";
          src = vicinae-store + "/extensions/hypr-keybinds";
        })
        (config.lib.vicinae.mkExtension {
          name = "nix";
          npmDepsHash = "sha256-TEyCCDjAtRYX2uH2TpLfe4/hTzyfMiyDhzVdyQXhEus=";
          src = vicinae-store + "/extensions/nix";
        })
        (config.lib.vicinae.mkExtension {
          name = "wikipedia";
          npmDepsHash = "sha256-3OjunlyOsXZe1MBT90tZlUSOZk+PUwFcXRtCple+fEc=";
          src = vicinae-store + "/extensions/wikipedia";
        })
        (config.lib.vicinae.mkExtension {
          name = "wiktionary";
          npmDepsHash = "sha256-C6IA0csz32kG+wxVcmstJ6ucXzSnNm+ceC1MhXI+ugI=";
          src = vicinae-store + "/extensions/wiktionary";
        })
      ];

    settings = {
      close_on_focus_loss = true;
      wrap_navigation = true;
      encrypt_sensitive_data = true;
      global_shortcuts.toggle = ""; # Done with Hyprland instead
      search_files_in_root = true;
      font.normal.size = lib.mkForce 11;
      telemetry.system_info = false;
      launcher_window = {
        client_side_decorations.enabled = true;
        compact_mode.enabled = true;
        # opacity = 0.8;
      };
      fallbacks = [
        "shortcuts:sct-ecosia"
        "files:search"
      ];
      providers = {
        calculator.entrypoints.history.alias = "=";
        core.entrypoints = {
          about.enabled = false;
          open-config-file.enabled = false;
          open-default-config.enabled = false;
          search-emojis.alias = ":";
          store.enabled = false;
        };
        developer.enabled = false;
        dictation.preferences = {
          model = "local=whisper-large-v3-turbo-q5_0";
          language = "auto";
          sound = true;
          pauseMedia = true;
          dictationAction = "paste";
        };
        files.preferences = {
          autoIndexing = true;
          # Vicinae (0.31) excludes exact absolute paths only (no names nor globs): its built-in list already skips
          # .git, .cache, __pycache__, .venv, venv, node_modules, .Trash, CACHEDIR.TAG dirs and *.noindex names
          indexingPaths = indexedDirs;
          excludedIndexingPaths = lib.concatMap (
            dir: map (name: "${dir}/${name}") indexExcludedNames
          ) indexExcludeRoots;
        };
        power.entrypoints = {
          power-off.alias = "off";
          reboot.alias = "boot";
        };
        raycast-compat = {
          enabled = false;
          entrypoints.store.enabled = false;
        };
        snippets.enabled = false;
        theme.enabled = false;
        shortcuts.entrypoints = shortcutAliases;
        system.entrypoints.run.alias = "$";
        ai.preferences = {
          providers = {
            antigravity = {
              type = "antigravity";
              fields = { };
            };
            claude-code = {
              type = "claude-code";
              fields = { };
            };
          };
          defaultModel = "claude-code=default";
          instructions = "";
          enableTools = true;
        };
        "@Gelei/bluetooth".preferences.connectionToggleable = true;
        "@dagimg-dot/wifi-commander".preferences.network-cli-tool = "nmcli";
        "@knoopx/nix" = {
          preferences = {
            searchUrl = "https://search.nixos.org/backend/latest-48-nixos-unstable/_search";
            homeManagerOptionsUrl = "https://home-manager-options.extranix.com/data/options-master.json";
          };
          entrypoints = {
            flake-packages.alias = "flake";
            home-manager-options.options.alias = "opt";
            packages.alias = "pkg";
          };
        };
        "@luleyleo/wiktionary".preferences = {
          source = "selected";
          resultLanguages = "en,fr";
        };
      };
    };
    systemd = {
      enable = true;
      autoStart = true;
    };
  };

  systemd.user = {
    # Sandboxed coding agents (home/module/ai.nix) get Vicinae's MCP tools through this proxy, which forwards
    # MCP over Ipc/mcpSend alone and only the tools below: Vicinae runs MCP tool calls without asking, and
    # clipboard history (secrets), system_open (launches apps) or core_write_config (adds agent commands Vicinae
    # runs unsandboxed) would let an agent out. Extension tools are blocked too, they run arbitrary extension code
    sockets.vicinae-agent-proxy = {
      Unit.Description = "Allowlisting Vicinae MCP socket for sandboxed coding agents";
      Socket = {
        ListenStream = "%t/vicinae-agent/vicinae.sock"; # Bound as $XDG_RUNTIME_DIR/vicinae/vicinae.sock in agents
        SocketMode = "0600";
        DirectoryMode = "0700";
      };
      Install.WantedBy = [ "sockets.target" ];
    };
    services.vicinae-agent-proxy = {
      Unit = {
        Description = "Allowlisting Vicinae MCP proxy for sandboxed coding agents";
        Requires = [ "vicinae-agent-proxy.socket" ];
      };
      Service = {
        ExecStart = pkgs.writers.writePython3 "vicinae-agent-proxy" {
          flakeIgnore = [ "E501" ]; # Long lines
        } (builtins.readFile ./agent-proxy.py);
        Environment = "VICINAE_AGENT_TOOLS=${
          lib.concatStringsSep "," [
            "files_search" # File names only, from the index
            "notes_search"
            "notes_read"
            "notes_write"
            "core_read_config" # API keys are stored apart, not in this file
            "core_read_themes"
          ]
        }";
        NoNewPrivileges = true;
        RestrictAddressFamilies = "AF_UNIX";
        LockPersonality = true;
        RestrictRealtime = true;
        SystemCallArchitectures = "native";
        MemoryMax = "128M";
      };
    };
    # Sandboxed browsers' vicinae-browser-link (tab switching, bookmarks, history) reach Vicinae only through
    # this proxy, which forwards browser methods alone: the raw socket would let them launch apps/commands
    sockets.vicinae-browser-proxy = {
      Unit.Description = "Allowlisting Vicinae socket for sandboxed browsers";
      Socket = {
        ListenStream = "%t/vicinae-browser/vicinae.sock"; # Bound as $XDG_RUNTIME_DIR/vicinae in browsers
        SocketMode = "0600";
        DirectoryMode = "0700";
      };
      Install.WantedBy = [ "sockets.target" ];
    };
    services.vicinae-browser-proxy = {
      Unit = {
        Description = "Allowlisting Vicinae proxy for sandboxed browsers";
        Requires = [ "vicinae-browser-proxy.socket" ];
      };
      Service = {
        ExecStart = pkgs.writers.writePython3 "vicinae-browser-proxy" {
          flakeIgnore = [ "E501" ]; # Long comment lines
        } (builtins.readFile ./browser-proxy.py);
        NoNewPrivileges = true;
        RestrictAddressFamilies = "AF_UNIX";
        LockPersonality = true;
        RestrictRealtime = true;
        SystemCallArchitectures = "native";
        MemoryMax = "128M";
      };
    };
  };

  xdg.dataFile = {
    "vicinae/scripts".source = ./script;
    "vicinae/shortcuts/shortcuts.json".text = builtins.toJSON shortcutsList;
    # "vicinae/snippets".source = ./snippet;
  };
}
