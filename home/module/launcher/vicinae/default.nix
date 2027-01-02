{
  pkgs,
  pkgs-unstable,
  vicinae-extensions,
  config,
  lib,
  ...
}:
let
  inherit (import ../../../../lib { inherit lib; }) flakeIgnore;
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
    package = pkgs-unstable.vicinae; # Bleeding edge features wanted

    # No npmDepsHash: dependencies come from each package-lock.json (importNpmLock), so `nix flake update
    # vicinae-extensions` is enough to update them. Install scripts stay skipped, as buildNpmPackage's default
    # npm hook did (bluetooth and systemd's optional native usocket fails to build with node-gyp)
    extensions =
      let
        mkExtension =
          name:
          (config.lib.vicinae.mkExtension {
            inherit name;
            src = vicinae-extensions + "/extensions/${name}";
          }).overrideAttrs
            { npmRebuildFlags = [ "--ignore-scripts" ]; };
      in
      [
        ((mkExtension "bluetooth").overrideAttrs (oldAttrs: {
          preBuild = (oldAttrs.preBuild or "") + ''
            echo "Patching node_modules for missing debug dependency..."
            mkdir -p node_modules/debug
            echo 'module.exports = function() { return function() {}; };' > node_modules/debug/index.js
            echo '{"name": "debug", "version": "9.9.9", "main": "index.js"}' > node_modules/debug/package.json
          '';
        }))
      ]
      ++ map mkExtension [
        "process-manager"
        "wifi-commander"
        "systemd"
        "it-tools"
        "hypr-keybinds"
        "nix"
        "wikipedia"
        "wiktionary"
      ];

    settings = {
      close_on_focus_loss = true;
      wrap_navigation = true;
      encrypt_sensitive_data = true;
      search_files_in_root = true; # NOTE What this does?
      global_shortcuts.toggle = ""; # Done with Hyprland instead
      font.normal.size = lib.mkForce 11;
      telemetry.system_info = false;
      launcher_window = {
        client_side_decorations.enabled = true;
        compact_mode.enabled = true;
      };
      fallbacks = [
        "shortcuts:sct-ecosia"
        "files:search"
      ];
      providers = {
        "@Gelei/bluetooth".preferences.connectionToggleable = true;
        "@dagimg-dot/wifi-commander".preferences.network-cli-tool = "nmcli";
        "@knoopx/nix" = {
          # preferences = {
          #   searchUrl = "https://search.nixos.org/backend/latest-48-nixos-unstable/_search";
          #   homeManagerOptionsUrl = "https://home-manager-options.extranix.com/data/options-master.json";
          # };
          entrypoints = {
            flake-packages.alias = "flake";
            home-manager-options.alias = "hm";
            options.alias = "opt";
            packages.alias = "pkg";
          };
        };
        "@luleyleo/wiktionary".preferences = {
          source = "selected";
          resultLanguages = "fr,en,es";
        };
        ai = {
          enabled = true;
          preferences = {
            providers = {
              antigravity = {
                type = "antigravity";
                # fields = { };
              };
              claude-code = {
                type = "claude-code";
                # fields = { };
              };
            };
            defaultModel = "claude-code:default";
            instructions = "";
            enableTools = true;
          };
        };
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
          model = "local:whisper-large-v3-turbo-q5_0";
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
        notes.preferences = {
          defaultDirectory = "~/author/vicinae-notes";
          directories = [ ];
          fontSize = null;
        };
        power.entrypoints = {
          power-off.alias = "off";
          reboot.alias = "boot";
        };
        raycast-compat = {
          enabled = false;
          entrypoints.store.enabled = false;
        };
        shortcuts.entrypoints = shortcutAliases;
        snippets = {
          enabled = false;
          preferences.enabled = false;
        };
        system.entrypoints.run.alias = "$";
        theme.enabled = false;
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
          inherit flakeIgnore;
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
          inherit flakeIgnore;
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
    "vicinae/scripts".source = ./script; # Only Vicinae commands: the proxies above stay out of it
    "vicinae/shortcuts/shortcuts.json".text = builtins.toJSON shortcutsList;
    # "vicinae/snippets".source = ./snippet;
  };
}
