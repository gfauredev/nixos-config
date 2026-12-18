{
  config,
  lib,
  pkgs,
  nixpak,
  ...
}: # Declarative Bubblewrap sandboxing helpers via NixPak & bwrap
let
  inherit (import ../../lib { inherit lib; }) readScript;
  mkNixPak = nixpak.lib.nixpak {
    inherit lib pkgs;
  };

  # Read-only empty directory used to shadow hidden directories inside mkAgent sandboxes
  emptyDir = pkgs.runCommandLocal "sandbox-empty-dir" { } "mkdir -p $out";

  # Wrap a package binary with extra CLI flags while preserving .desktop files and meta
  wrapFlags =
    pkg: flags:
    let
      prog = baseNameOf (lib.getExe pkg);
    in
    pkgs.symlinkJoin {
      name = "${pkg.pname or pkg.name}-wrapped";
      paths = [ pkg ];
      nativeBuildInputs = [ pkgs.makeWrapper ];
      postBuild = ''
        if [ -d "$out/share/applications" ]; then
          cp -rL --no-preserve=mode "$out/share/applications" "$out/share/applications.tmp"
          rm -rf "$out/share/applications"
          mv "$out/share/applications.tmp" "$out/share/applications"
          for f in "$out/share/applications"/*.desktop; do
            [ -f "$f" ] && substituteInPlace "$f" --replace-quiet "${pkg}" "$out"
          done
        fi
        wrapProgram "$out/bin/${prog}" ${
          lib.concatMapStringsSep " " (f: "--add-flags ${lib.escapeShellArg f}") flags
        }
      '';
      meta = (pkg.meta or { }) // {
        mainProgram = prog;
      };
    };

  # Minimal localhost-only /etc/hosts for anti-fingerprinting sandboxes (avoids leaking host hostname)
  minimalHostsFile = pkgs.writeText "sandbox-hosts" ''
    127.0.0.1 localhost
    ::1 localhost
  '';

  # Shared GUI base module (Wayland, GPU, fonts, locale, timezone, portals, isolated /tmp)
  # Audio sockets default to false (opt-in per app): `pulse` (pipewire-pulse) carries the sound of apps using the
  # PulseAudio API (browsers, Electron, Wine), `pipewire` only native PipeWire clients & camera/screen capture;
  # network is overridable via mkDefault
  guiBase =
    { config, sloth, ... }: # NixPak module config (not Home Manager's)
    {
      gpu.enable = true;
      fonts.enable = true;
      locale.enable = true;
      timeZone.enable = true;
      etc.sslCertificates.enable = false; # Bind host /etc/ssl & /etc/pki directly so security.pki.certificates aren’t overmounted by stock pkgs.cacert

      dbus = {
        enable = true;
        policies = {
          "org.freedesktop.Notifications" = "talk";
          "org.freedesktop.portal.Desktop" = "talk";
          "org.freedesktop.portal.Documents" = "talk";
        };
      };

      bubblewrap = {
        network = lib.mkDefault true;
        newSession = true;
        dieWithParent = true;
        clearEnv = true;
        sockets = {
          wayland = true;
          pipewire = lib.mkDefault false;
          pulse = lib.mkDefault false;
        };
        tmpfs = [
          "/tmp"
          "/dev/shm"
        ];
        bind = {
          # sockets.x11 binds /tmp/.X11-unix before NixPak mounts the /tmp tmpfs over it: bind it again among
          # the device binds, mounted after (read-write: the sandbox could add sockets next to Xwayland's)
          dev = lib.mkIf config.bubblewrap.sockets.x11 [ "/tmp/.X11-unix" ];
          # Document portal view of this app ID only: files picked via the FileChooser portal (open/save,
          # downloads) appear under $XDG_RUNTIME_DIR/doc/<id>/, nothing else from the host filesystem
          rw = [
            [
              (sloth.concat' sloth.runtimeDir "/doc/by-app/${config.flatpak.appId}")
              (sloth.concat' sloth.runtimeDir "/doc")
            ]
          ];
          ro = [
            "/etc/passwd"
            "/etc/group"
            "/etc/ssl/certs" # Include host-trusted CAs (e.g. Caddy local root CA)
            "/etc/ssl/trust-source" # Host p11-kit trust store (Firefox ImportEnterpriseRoots / Chromium NSS)
            "/etc/pki" # Host PKI compatibility symlinks (/etc/pki/tls/certs/ca-bundle.crt)
            "/etc/static/ssl" # Resolve NixOS /etc/ssl/* -> /etc/static/ssl symlinks inside sandbox
            "/etc/static/pki" # Resolve NixOS /etc/pki/* -> /etc/static/pki symlinks inside sandbox
            "/run/current-system/sw/share/icons"
            "/run/current-system/sw/share/themes"
            (sloth.concat' sloth.homeDir "/.themes")
            (sloth.concat' sloth.homeDir "/.nix-profile/share/icons")
            (sloth.concat' sloth.homeDir "/.nix-profile/share/themes")
            (sloth.concat' sloth.xdgConfigHome "/fontconfig")
            (sloth.concat' sloth.xdgConfigHome "/gtk-3.0")
            (sloth.concat' sloth.xdgConfigHome "/gtk-4.0")
            (sloth.concat' sloth.xdgConfigHome "/dconf")
            (sloth.concat' sloth.xdgConfigHome "/qt5ct")
            (sloth.concat' sloth.xdgConfigHome "/qt6ct")
            (sloth.concat' sloth.xdgConfigHome "/Kvantum")
            (sloth.concat' sloth.xdgConfigHome "/kdeglobals")
          ];
        };
        env = {
          HOME = sloth.homeDir;
          USER = sloth.envOr "USER" "user";
          XDG_CONFIG_HOME = sloth.xdgConfigHome;
          XDG_DATA_HOME = sloth.xdgDataHome;
          XDG_STATE_HOME = sloth.xdgStateHome;
          XDG_CACHE_HOME = sloth.xdgCacheHome;
          XDG_RUNTIME_DIR = sloth.runtimeDir;
          XDG_DATA_DIRS = sloth.concat' sloth.homeDir "/.nix-profile/share:/run/current-system/sw/share";
          XDG_SESSION_TYPE = sloth.envOr "XDG_SESSION_TYPE" "wayland";
          XDG_CURRENT_DESKTOP = "Hyprland";
          WAYLAND_DISPLAY = sloth.envOr "WAYLAND_DISPLAY" "wayland-0";
          LANG = sloth.envOr "LANG" "en_GB.UTF-8";
          GTK_USE_PORTAL = "1";
          GTK_IM_MODULE = "simple";
          GTK_THEME = "adw-gtk3-dark";
          QT_QPA_PLATFORMTHEME = sloth.envOr "QT_QPA_PLATFORMTHEME" "qtct";
          QT_STYLE_OVERRIDE = sloth.envOr "QT_STYLE_OVERRIDE" "kvantum";
          NIXOS_OZONE_WL = "1";
          XCURSOR_THEME = sloth.envOr "XCURSOR_THEME" "Bibata-Modern-Ice";
          XCURSOR_SIZE = sloth.envOr "XCURSOR_SIZE" "22";
          SSL_CERT_FILE = "/etc/ssl/certs/ca-bundle.crt";
          PATH = "/run/current-system/sw/bin";
        };
      };
    };

  # Minimal anti-fingerprinting GUI base (for Tor Browser: no portals/D-Bus, no host timezone/CAs/PipeWire/hosts/store)
  minimalGuiBase =
    { sloth, ... }:
    {
      gpu = {
        enable = true;
        provider = "bundle"; # Self-contained GPU drivers so bindEntireStore = false works cleanly
      };
      fonts.enable = true;
      dbus.enable = lib.mkDefault false;

      bubblewrap = {
        network = lib.mkDefault true;
        newSession = true;
        dieWithParent = true;
        clearEnv = true;
        bindEntireStore = false;
        extraStorePaths = [ minimalHostsFile ];
        sockets = {
          wayland = true;
          pipewire = lib.mkDefault false;
          pulse = lib.mkDefault false;
        };
        tmpfs = [
          "/tmp"
          "/dev/shm"
        ];
        bind.ro = lib.mkAfter [
          [
            "${minimalHostsFile}"
            "/etc/hosts"
          ]
        ];
        env = {
          HOME = sloth.homeDir;
          XDG_CONFIG_HOME = sloth.xdgConfigHome;
          XDG_DATA_HOME = sloth.xdgDataHome;
          XDG_CACHE_HOME = sloth.xdgCacheHome;
          XDG_RUNTIME_DIR = sloth.runtimeDir;
          WAYLAND_DISPLAY = sloth.envOr "WAYLAND_DISPLAY" "wayland-0";
          LANG = "C.UTF-8";
          TZ = "UTC";
          PATH = "/run/current-system/sw/bin";
        };
      };
    };

  # Shared CLI base module (isolated $HOME & /nix/store: only explicit app closure and state dirs)
  cliBase =
    { config, sloth, ... }:
    {
      locale.enable = true;
      timeZone.enable = true;
      etc.sslCertificates.enable = true;
      dbus.enable = lib.mkDefault false;

      bubblewrap = {
        network = lib.mkDefault true;
        dieWithParent = true;
        clearEnv = true;
        bindEntireStore = false;
        extraStorePaths = [
          pkgs.dash
          pkgs.coreutils
          pkgs.cacert
          pkgs.cacert.p11kit
          config.locale.package
        ];
        tmpfs = [ "/tmp" ];
        bind.ro = [
          [
            "${pkgs.dash}/bin/dash"
            "/bin/sh"
          ]
          [
            "${pkgs.coreutils}/bin/env"
            "/usr/bin/env"
          ]
          "/etc/passwd"
          "/etc/group"
          "/etc/nsswitch.conf"
          # Only expose non-secret git config & ignore (never credential files)
          (sloth.concat' sloth.xdgConfigHome "/git/config")
          (sloth.concat' sloth.xdgConfigHome "/git/ignore")
        ];
        env = {
          HOME = sloth.homeDir;
          USER = sloth.envOr "USER" "user";
          XDG_CONFIG_HOME = sloth.xdgConfigHome;
          XDG_DATA_HOME = sloth.xdgDataHome;
          XDG_STATE_HOME = sloth.xdgStateHome;
          XDG_CACHE_HOME = sloth.xdgCacheHome;
          XDG_RUNTIME_DIR = sloth.runtimeDir;
          TERM = sloth.envOr "TERM" "xterm-256color";
          COLORTERM = sloth.envOr "COLORTERM" "truecolor";
          LANG = sloth.envOr "LANG" "en_GB.UTF-8";
          SSL_CERT_FILE = "/etc/ssl/certs/ca-bundle.crt";
          PATH = "/bin:/usr/bin";
        };
      };
    };

  # resolv.conf inside pasta-isolated sandboxes (routes DNS via pasta --dns-forward to host Blocky)
  agentResolvConf = pkgs.writeText "agent-resolv.conf" ''
    nameserver 169.254.1.1
    options edns0 timeout:6 attempts:2
  '';

  # Static nftables LAN/RFC1918/link-local/ULA egress block for pasta-isolated NixPak apps
  isolatedNetNftFile = pkgs.writeText "sandbox-egress.nft" ''
    table inet sandbox-egress {
      chain output {
        type filter hook output priority filter; policy accept;
        oifname "lo" accept
        ip daddr 169.254.1.1 meta l4proto { tcp, udp } th dport 53 accept
        meta l4proto icmpv6 icmpv6 type { nd-neighbor-solicit, nd-neighbor-advert, nd-router-solicit } accept
        ip daddr { 0.0.0.0/8, 10.0.0.0/8, 100.64.0.0/10, 169.254.0.0/16, 172.16.0.0/12, 192.0.0.0/24, 192.168.0.0/16, 198.18.0.0/15, 224.0.0.0/4, 240.0.0.0/4 } reject with icmp type admin-prohibited
        ip6 daddr { ::/128, 100::/64, 64:ff9b::0.0.0.0/104, 64:ff9b::10.0.0.0/104, 64:ff9b::100.64.0.0/106, 64:ff9b::127.0.0.0/104, 64:ff9b::169.254.0.0/112, 64:ff9b::172.16.0.0/108, 64:ff9b::192.0.0.0/120, 64:ff9b::192.168.0.0/112, 64:ff9b::198.18.0.0/111, 64:ff9b::224.0.0.0/100, 64:ff9b::240.0.0.0/100, 64:ff9b:1::/48, fc00::/7, fe80::/10, ff00::/8, ::ffff:0.0.0.0/104, ::ffff:10.0.0.0/104, ::ffff:100.64.0.0/106, ::ffff:127.0.0.0/104, ::ffff:169.254.0.0/112, ::ffff:172.16.0.0/108, ::ffff:192.0.0.0/120, ::ffff:192.168.0.0/112, ::ffff:198.18.0.0/111, ::ffff:224.0.0.0/100, ::ffff:240.0.0.0/100 } reject with icmpv6 type admin-prohibited
      }
    }
  '';

  # NixPak module fragment overriding /etc/resolv.conf for pasta --dns-forward 169.254.1.1
  isolatedNetModule = {
    bubblewrap = {
      extraStorePaths = [ agentResolvConf ];
      bind.ro = lib.mkAfter [
        [
          "${agentResolvConf}"
          "/etc/resolv.conf"
        ]
      ];
    };
  };

  # Run a program inside a pasta user+netns with LAN/loopback egress blocked: isolated-net-run PROGRAM [ARGS…]
  isolatedNetRun = pkgs.writeScript "isolated-net-run" ''
    #!${pkgs.dash}/bin/dash
    DASH=${pkgs.dash}/bin/dash
    ID=${pkgs.coreutils}/bin/id
    NFT=${pkgs.nftables}/bin/nft
    NFT_RULES=${isolatedNetNftFile}
    PASTA=${pkgs.passt}/bin/pasta
    UNSHARE=${pkgs.util-linux}/bin/unshare
    ${readScript ./script/isolated-net-run.sh}
  '';

  # Wrap every entrypoint of a NixPak package inside a pasta user+netns with LAN/loopback egress blocked
  wrapIsolatedNet =
    pkgOrPak:
    let
      pkg = if pkgOrPak ? config && pkgOrPak.config ? env then pkgOrPak.config.env else pkgOrPak;
    in
    pkgs.symlinkJoin {
      name = "${pkg.pname or pkg.name}-net-isolated";
      paths = [ pkg ];
      # Read by the build script below
      WRAPPED_PKG = pkg;
      # NixPak rewrites absolute Exec= paths in .desktop files to config.script (not config.env)
      NIXPAK_SCRIPT = lib.attrByPath [ "config" "script" ] "" pkgOrPak;
      ISOLATED_NET_RUN = isolatedNetRun;
      DASH = "${pkgs.dash}/bin/dash";
      postBuild = ". ${./script/wrap-isolated-net.sh}";
      meta = pkg.meta or { };
    };

  # Network-isolate a NixPak app: pasta netns when it has network, bwrap's own empty netns otherwise
  isolateNet = pak: if pak.config.bubblewrap.network then wrapIsolatedNet pak else pak.config.env;

  syncthingGuiPort =
    let
      addr = config.services.syncthing.guiAddress or "";
    in
    lib.optional (addr != "" && !lib.hasPrefix "/" addr) (
      lib.toInt (lib.last (lib.splitString ":" addr))
    );
  # Host-local services sandboxes must never reach (only mkBrowser apps share host loopback):
  # Syncthing GUI/REST, ActivityWatch, and the system-wide LanguageTool server (NixOS default port)
  browserOnlyPorts =
    lib.optionals (config.services.syncthing.enable or false) syncthingGuiPort
    ++ lib.optional (config.services.activitywatch.enable or false) (
      config.services.activitywatch.settings.port or 5600
    )
    ++ [ 8081 ];

  # Agents' default development port range, forwarded both ways only while a server listens on it
  defaultAgentDevPorts = "8000-8999";

  stateBases = [
    "home"
    "xdgConfig"
    "xdgData"
    "xdgState"
    "xdgCache"
  ];
in
{
  options.sandbox.agentProjects = lib.mkOption {
    type = lib.types.attrsOf (
      lib.types.submodule {
        options = {
          allow = lib.mkOption {
            type = lib.types.listOf (lib.types.strMatching "[^[:space:],]+");
            default = [ ];
            example = [
              "5432"
              "192.168.1.20:8443"
              "10.0.0.0/24:5000-5010"
              "[fd00::5]:22"
            ];
            description = ''
              Destinations agents started in this project (or below) may reach: host loopback ports (`PORT`,
              `localhost:PORT`), LAN addresses or CIDRs, every port or limited to `:PORT[-PORT]` (TCP & UDP),
              IPv6 ones bracketed when limited (`[fd00::5]:22`)
            '';
          };
          devPorts = lib.mkOption {
            type = lib.types.nullOr (lib.types.strMatching "[0-9]+-[0-9]+|none");
            default = null;
            example = "3000-3999";
            description = "Development port range forwarded both ways while bound (null: the agent's default)";
          };
        };
      }
    );
    default = { };
    example = {
      "author/shop".allow = [ "localhost:5432" ];
      "author/home-automation" = {
        allow = [ "192.168.1.50:1883" ];
        devPorts = "3000-3999";
      };
    };
    description = "Per-project network allowances of mkAgent sandboxes, keyed by project directory relative to $HOME";
  };

  config.lib.sandbox = {
    inherit wrapFlags wrapIsolatedNet;

    # Network policy: every builder except mkBrowser runs the app in a pasta user+netns with host
    # loopback unmapped and LAN egress blocked, so sandboxed apps can never reach host-local services
    # (Syncthing GUI/REST, ActivityWatch, Caddy, LanguageTool…). Apps setting bubblewrap.network = false
    # get bwrap's empty netns instead. Only browsers need host loopback (local web UIs, Caddy, LanguageTool).
    mkBrowser =
      module:
      (mkNixPak {
        config.imports = [
          guiBase
          module
        ];
      }).config.env;

    mkGui =
      module:
      isolateNet (mkNixPak {
        config.imports = [
          guiBase
          isolatedNetModule
          module
        ];
      });

    mkMinimalGui =
      module:
      isolateNet (mkNixPak {
        config.imports = [
          minimalGuiBase
          isolatedNetModule
          module
        ];
      });

    mkCli =
      module:
      isolateNet (mkNixPak {
        config.imports = [
          cliBase
          isolatedNetModule
          module
        ];
      });

    # Hardened Bubblewrap + pasta sandbox for AI coding agents:
    # - Refuses launch unless $PWD is >= 2 levels below $HOME and has NO hidden path component,
    #   or is exactly one of the workDirs (e.g. Vicinae's ACP scratch dir, empty & agent-only), which may bind
    #   $XDG_RUNTIME_DIR sockets (e.g. a filtering proxy) for agents started there only
    # - Mounts .git read-only with .git/hooks and .git/config shadowed (other hidden files/dirs/sockets/FIFOs shadowed)
    # - Drops all userns capabilities (--cap-drop ALL) and clears env (--clearenv) with explicit allowlist
    # - Blocks host localhost AND all LAN/RFC1918/link-local/ULA destinations by default via pasta + in-netns nftables
    #   (opt-in host ports & LAN destinations, optionally port-limited, via allowLocalPorts / allowLanCidrs,
    #   per project via sandbox.agentProjects, or per launch via AGENT_ALLOW)
    # - Forwards the devPorts range (default 8000-8999, AGENT_DEV_PORTS overrides, "none" disables) both ways,
    #   each port only while bound: host dev servers reachable from the sandbox, the agent's on the host loopback
    #   (browser-only host services excluded)
    # - Exposes read-only /run/current-system/sw/bin & ~/.nix-profile/bin so standard CLI tooling works outside direnv
    # - Isolates $HOME to only the agent's own explicit structured stateDirs
    mkAgent =
      {
        package,
        stateDirs ? [ ],
        stateFiles ? [ ],
        workDirs ? [ ],
        allowLocalPorts ? [ ],
        devPorts ? defaultAgentDevPorts,
        allowLanCidrs ? [ ],
        allowedEnvVars ? [ ],
        extraEnv ? { },
      }:
      let
        exe = lib.getExe package;
        prog = baseNameOf exe;
        # Validated relative path below a base directory (structured { base; path; } entries)
        safeRelPath =
          what: path:
          let
            relPath = lib.removePrefix "/" path;
          in
          assert lib.assertMsg (
            !(lib.hasInfix ".." relPath) && relPath != ""
          ) "mkAgent: ${what} must be a non-empty relative path without '..': ${path}";
          relPath;
        checkBase =
          what: base:
          assert lib.assertMsg (builtins.elem base stateBases)
            "mkAgent: invalid ${what} base '${base}' (expected one of ${lib.concatStringsSep ", " stateBases})";
          base;
        basePath = what: entry: [
          (checkBase what entry.base)
          (safeRelPath "${what} path" entry.path)
        ];
        # Exact extra launch directories exempt from the location checks (e.g. a launcher's ACP scratch dir),
        # with $XDG_RUNTIME_DIR sockets bound only for agents started there ({ source; target; } relative paths)
        workDirEntries = lib.concatMap (
          entry:
          let
            sockets = entry.sockets or [ ];
          in
          basePath "workDirs" entry
          ++ [ (toString (builtins.length sockets)) ]
          ++ lib.concatMap (sock: [
            (safeRelPath "workDirs socket source" sock.source)
            (safeRelPath "workDirs socket target" sock.target)
          ]) sockets
        ) workDirs;
        stateFileEntries = lib.concatMap (
          entry: basePath "stateFiles" entry ++ [ (entry.defaultContent or "") ]
        ) stateFiles;
        deniedLocalPorts = lib.intersectLists allowLocalPorts browserOnlyPorts;
        shellArray = name: values: "${name}=(${lib.escapeShellArgs values})";
        shellVar = name: value: "${name}=${lib.escapeShellArg value}";
      in
      assert lib.assertMsg (deniedLocalPorts == [ ])
        "mkAgent: allowLocalPorts must not expose browser-only host services (ports ${
          lib.concatMapStringsSep ", " toString deniedLocalPorts
        })";
      assert lib.assertMsg (
        builtins.match "[0-9]+-[0-9]+|none|" devPorts != null
      ) "mkAgent: devPorts must be a \"FIRST-LAST\" port range or \"none\" (got '${devPorts}')";
      pkgs.writeShellApplication {
        name = prog;
        runtimeInputs = [
          pkgs.bubblewrap
          pkgs.coreutils
          pkgs.direnv
          pkgs.findutils
          pkgs.nftables
          pkgs.passt
        ];
        text = lib.concatLines [
          (shellVar "PROG" prog)
          (shellVar "EXE" exe)
          (shellVar "EMPTY_DIR" "${emptyDir}")
          (shellVar "DASH_BIN" "${pkgs.dash}/bin/dash")
          (shellVar "ENV_BIN" "${pkgs.coreutils}/bin/env")
          (shellVar "RESOLV_CONF" "${agentResolvConf}")
          (shellArray "DENIED_PORTS" (map toString browserOnlyPorts))
          (shellVar "DEFAULT_PORTS" (lib.concatMapStringsSep " " toString allowLocalPorts))
          (shellVar "DEFAULT_DEV_PORTS" devPorts)
          (shellVar "DEFAULT_LAN" (lib.concatStringsSep " " allowLanCidrs))
          (shellVar "DEFAULT_ENV" (lib.concatStringsSep " " allowedEnvVars))
          (shellArray "STATE_DIRS" (lib.concatMap (basePath "stateDirs") stateDirs))
          (shellArray "STATE_FILES" stateFileEntries)
          (shellArray "WORK_DIRS" workDirEntries)
          (shellArray "EXTRA_ENV" (
            lib.concatLists (
              lib.mapAttrsToList (k: v: [
                k
                v
              ]) extraEnv
            )
          ))
          (shellArray "PROJECT_RULES" (
            lib.concatLists (
              lib.mapAttrsToList (path: project: [
                (
                  assert lib.assertMsg (
                    !(lib.hasPrefix "/" path || lib.hasPrefix "~" path)
                  ) "sandbox.agentProjects keys are relative to $HOME, without a leading / or ~: ${path}";
                  safeRelPath "sandbox.agentProjects key" path
                )
                (lib.concatStringsSep " " project.allow)
                (if project.devPorts == null then "-" else project.devPorts)
              ]) config.sandbox.agentProjects
            )
          ))
          (readScript ./script/agent-sandbox.bash)
        ];
      };
  };
}
