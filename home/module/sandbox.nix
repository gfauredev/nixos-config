{
  config,
  lib,
  pkgs,
  nixpak,
  ...
}: # Declarative Bubblewrap sandboxing helpers via NixPak & bwrap
let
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

  # Wrap every entrypoint of a NixPak package inside a pasta user+netns with LAN/loopback egress blocked
  wrapIsolatedNet =
    pkgOrPak:
    let
      pkg = if pkgOrPak ? config && pkgOrPak.config ? env then pkgOrPak.config.env else pkgOrPak;
      # NixPak rewrites absolute Exec= paths in .desktop files to config.script (not config.env)
      scriptOut = lib.attrByPath [ "config" "script" ] null pkgOrPak;
    in
    pkgs.symlinkJoin {
      name = "${pkg.pname or pkg.name}-net-isolated";
      paths = [ pkg ];
      postBuild = ''
        # lndir keeps symlinked top-level dirs (e.g. NixPak linking share/ straight to the app) as links into
        # the read-only store: turn them into real symlink trees so .desktop files and bin/ can be rewritten
        for dir in "$out/share" "$out/bin"; do
          if [ -L "$dir" ]; then
            target=$(readlink -f "$dir")
            rm "$dir"
            cp -rs --no-preserve=mode "$target/." "$dir"
          fi
        done
        if [ -d "$out/share/applications" ]; then
          cp -rL --no-preserve=mode "$out/share/applications" "$out/share/applications.tmp"
          rm -rf "$out/share/applications"
          mv "$out/share/applications.tmp" "$out/share/applications"
          for f in "$out/share/applications"/*.desktop; do
            [ -f "$f" ] || continue
            substituteInPlace "$f" --replace-quiet "${pkg}" "$out"
            ${lib.optionalString (scriptOut != null) ''
              substituteInPlace "$f" --replace-quiet "${scriptOut}" "$out"
            ''}
            if grep -E '^[[:space:]]*Exec=' "$f" | grep -F '/nix/store/' | grep -Fvq "$out/bin/"; then
              echo "wrapIsolatedNet: unrewritten /nix/store Exec= path in $f" >&2
              exit 1
            fi
          done
        fi
        if [ -d "$out/bin" ]; then
          for bin in "$out/bin"/*; do
            [ -e "$bin" ] || continue
            name=$(basename -- "$bin")
            target="${pkg}/bin/$name"
            rm -f "$bin"
            cat > "$bin" <<EOF
        #!${pkgs.dash}/bin/dash
        # pasta maps the caller to uid 0 (with full caps) in its userns: after loading nft rules,
        # map back to the real uid/gid so the app never runs as namespace root (Chromium/Electron refuse it)
        outer_uid=\$(${pkgs.coreutils}/bin/id -u)
        outer_gid=\$(${pkgs.coreutils}/bin/id -g)
        exec ${pkgs.passt}/bin/pasta \
          --quiet \
          --config-net \
          --map-host-loopback none \
          --map-guest-addr none \
          --dns-forward 169.254.1.1 \
          -t none \
          -u none \
          -T none \
          -U none -- \
          ${pkgs.dash}/bin/dash -eu -c '
            "\$1" -f "\$2"
            uid="\$3"
            gid="\$4"
            shift 4
            exec ${pkgs.util-linux}/bin/unshare --user --map-user="\$uid" --map-group="\$gid" -- "\$@"
          ' _ ${pkgs.nftables}/bin/nft ${isolatedNetNftFile} "\$outer_uid" "\$outer_gid" "$target" "\$@"
        EOF
            chmod 0755 "$bin"
          done
        fi
      '';
      meta = pkg.meta or { };
    };

  # Network-isolate a NixPak app: pasta netns when it has network, bwrap's own empty netns otherwise
  isolateNet = pak: if pak.config.bubblewrap.network then wrapIsolatedNet pak else pak.config.env;

  # Host-local services sandboxes must never reach (only mkBrowser apps share host loopback)
  syncthingGuiPort =
    let
      addr = config.services.syncthing.guiAddress or "";
    in
    lib.optional (addr != "" && !lib.hasPrefix "/" addr) (
      lib.toInt (lib.last (lib.splitString ":" addr))
    );
  browserOnlyPorts =
    lib.optionals (config.services.syncthing.enable or false) syncthingGuiPort
    ++ lib.optional (config.services.activitywatch.enable or false) (
      config.services.activitywatch.settings.port or 5600
    );

  stateBaseVar = {
    home = "$home_real";
    xdgConfig = "$XDG_CONFIG_HOME";
    xdgData = "$XDG_DATA_HOME";
    xdgState = "$XDG_STATE_HOME";
    xdgCache = "$XDG_CACHE_HOME";
  };
in
{
  lib.sandbox = {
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
    #   (opt-in host ports via allowLocalPorts / AGENT_ALLOW_PORTS; opt-in LAN CIDRs via allowLanCidrs / AGENT_ALLOW_LAN)
    # - Exposes read-only /run/current-system/sw/bin & ~/.nix-profile/bin so standard CLI tooling works outside direnv
    # - Isolates $HOME to only the agent's own explicit structured stateDirs
    mkAgent =
      {
        package,
        stateDirs ? [ ],
        stateFiles ? [ ],
        workDirs ? [ ],
        allowLocalPorts ? [ ],
        allowLanCidrs ? [ ],
        allowedEnvVars ? [ ],
        extraEnv ? { },
      }:
      let
        exe = lib.getExe package;
        prog = baseNameOf exe;
        renderStateDir =
          entry:
          let
            baseVar =
              stateBaseVar.${entry.base}
                or (throw "mkAgent: invalid stateDirs base '${entry.base}' (expected one of home, xdgConfig, xdgData, xdgState, xdgCache)");
            relPath = lib.removePrefix "/" entry.path;
          in
          assert lib.assertMsg (
            !(lib.hasInfix ".." relPath) && relPath != ""
          ) "mkAgent: stateDirs path must be a non-empty relative path without '..': ${entry.path}";
          ''
            state_dir="${baseVar}/"${lib.escapeShellArg relPath}
            mkdir -p "$state_dir"
            bwrap_args+=(--bind "$state_dir" "$state_dir")
          '';
        renderStateFile =
          entry:
          let
            baseVar =
              stateBaseVar.${entry.base}
                or (throw "mkAgent: invalid stateFiles base '${entry.base}' (expected one of home, xdgConfig, xdgData, xdgState, xdgCache)");
            relPath = lib.removePrefix "/" entry.path;
            defaultContent = entry.defaultContent or "";
          in
          assert lib.assertMsg (
            !(lib.hasInfix ".." relPath) && relPath != ""
          ) "mkAgent: stateFiles path must be a non-empty relative path without '..': ${entry.path}";
          ''
            state_file="${baseVar}/"${lib.escapeShellArg relPath}
            mkdir -p "$(dirname -- "$state_file")"
            if [ ! -e "$state_file" ]; then
              printf '%s' ${lib.escapeShellArg defaultContent} > "$state_file"
              chmod 0600 "$state_file"
            fi
            bwrap_args+=(--bind "$state_file" "$state_file")
          '';
        # Exact extra launch directories exempt from the location checks (e.g. a launcher's ACP scratch dir),
        # with $XDG_RUNTIME_DIR sockets bound only for agents started there ({ source; target; } relative paths)
        safeRelPath =
          what: path:
          let
            relPath = lib.removePrefix "/" path;
          in
          assert lib.assertMsg (
            !(lib.hasInfix ".." relPath) && relPath != ""
          ) "mkAgent: ${what} must be a non-empty relative path without '..': ${path}";
          relPath;
        renderWorkDir =
          entry:
          let
            baseVar =
              stateBaseVar.${entry.base}
                or (throw "mkAgent: invalid workDirs base '${entry.base}' (expected one of home, xdgConfig, xdgData, xdgState, xdgCache)");
            runtimePath = what: path: ''"$XDG_RUNTIME_DIR/"${lib.escapeShellArg (safeRelPath what path)}'';
            socketBinds = lib.concatMapStrings (
              sock:
              "\n  work_dir_binds+=(--ro-bind-try ${runtimePath "workDirs socket source" sock.source} ${runtimePath "workDirs socket target" sock.target})"
            ) (entry.sockets or [ ]);
          in
          ''
            work_dir="${baseVar}/"${lib.escapeShellArg (safeRelPath "workDirs path" entry.path)}
            if [ "$pwd_real" = "$(realpath -m -- "$work_dir")" ]; then
              exempt_pwd=1${socketBinds}
            fi
          '';
        workDirList = lib.concatMapStringsSep "\n" renderWorkDir workDirs;
        stateDirMounts = lib.concatMapStringsSep "\n" renderStateDir stateDirs;
        stateFileMounts = lib.concatMapStringsSep "\n" renderStateFile stateFiles;
        extraEnvFlags = lib.concatStringsSep "\n" (
          lib.mapAttrsToList (
            k: v: "bwrap_args+=(--setenv ${lib.escapeShellArg k} ${lib.escapeShellArg v})"
          ) extraEnv
        );
        defaultPortsStr =
          let
            denied = lib.intersectLists allowLocalPorts browserOnlyPorts;
          in
          if denied == [ ] then
            lib.concatMapStringsSep " " toString allowLocalPorts
          else
            throw "mkAgent: allowLocalPorts must not expose browser-only host services (ports ${
              lib.concatMapStringsSep ", " toString denied
            })";
        deniedPortsStr = lib.concatMapStringsSep " " toString browserOnlyPorts;
        defaultLanCidrsStr = lib.concatStringsSep " " allowLanCidrs;
        defaultEnvVarsStr = lib.concatStringsSep " " allowedEnvVars;
      in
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
        text = ''
          pwd_real=$(realpath -e "$PWD")
          home_real=$(realpath -e "$HOME")
          outer_uid=$(id -u)
          outer_gid=$(id -g)

          XDG_CONFIG_HOME="''${XDG_CONFIG_HOME:-$home_real/.config}"
          XDG_DATA_HOME="''${XDG_DATA_HOME:-$home_real/.local/share}"
          XDG_STATE_HOME="''${XDG_STATE_HOME:-$home_real/.local/state}"
          XDG_CACHE_HOME="''${XDG_CACHE_HOME:-$home_real/.cache}"

          # Only the exact directories listed in workDirs skip the location checks, never their subdirectories
          XDG_RUNTIME_DIR="''${XDG_RUNTIME_DIR:-/run/user/$outer_uid}"
          exempt_pwd=0
          work_dir_binds=()
          ${workDirList}

          if [ "$exempt_pwd" -eq 0 ]; then
            case "$pwd_real" in
            "$home_real"/*/*) ;;
            *)
              printf '%s: refusing to run in %s (must be at least two levels below %s, e.g. ~/author/project)\n' \
                "${prog}" "$pwd_real" "$home_real" >&2
              exit 1
              ;;
            esac

            rel_pwd="''${pwd_real#"$home_real"/}"
            case "$rel_pwd" in
            .* | */.*)
              printf '%s: refusing to run inside a hidden directory (%s)\n' "${prog}" "$pwd_real" >&2
              exit 1
              ;;
            esac
          fi

          # Isolate network via pasta: host localhost is blocked by default; opt-in ports via AGENT_ALLOW_PORTS="8080,3000"
          pasta_args=(
            --quiet
            --config-net
            --map-host-loopback none
            --map-guest-addr none
            --dns-forward 169.254.1.1
            -t none
            -u none
            -U none
          )
          denied_ports=(${deniedPortsStr})
          raw_ports="${defaultPortsStr} ''${AGENT_ALLOW_PORTS:-}"
          raw_ports="''${raw_ports//,/ }"
          read -r -a port_list <<< "$raw_ports"
          has_ports=0
          for port in "''${port_list[@]}"; do
            case "$port" in
            *[!0-9]* | "")
              printf '%s: invalid AGENT_ALLOW_PORTS entry: %s\n' "${prog}" "$port" >&2
              exit 2
              ;;
            esac
            if [ "$port" -lt 1 ] || [ "$port" -gt 65535 ]; then
              printf '%s: port out of range (1-65535): %s\n' "${prog}" "$port" >&2
              exit 2
            fi
            for denied in "''${denied_ports[@]}"; do
              if [ "$port" -eq "$denied" ]; then
                printf '%s: port %s is a browser-only host service (Syncthing/ActivityWatch), refusing\n' "${prog}" "$port" >&2
                exit 2
              fi
            done
            pasta_args+=(-T "$port")
            has_ports=1
          done
          if [ "$has_ports" -eq 0 ]; then
            pasta_args+=(-T none)
          fi

          # Block all LAN/RFC1918/CGNAT/link-local/ULA egress inside pasta netns by default; opt-in CIDRs via AGENT_ALLOW_LAN
          raw_lan="${defaultLanCidrsStr} ''${AGENT_ALLOW_LAN:-}"
          raw_lan="''${raw_lan//,/ }"
          read -r -a lan_list <<< "$raw_lan"
          allow_v4=()
          allow_v6=()
          for cidr in "''${lan_list[@]}"; do
            if [[ "$cidr" =~ ^([0-9]{1,3}\.){3}[0-9]{1,3}(/([0-9]|[12][0-9]|3[0-2]))?$ ]]; then
              allow_v4+=("$cidr")
            elif [[ "$cidr" =~ ^[0-9a-fA-F:]+(/([0-9]|[1-9][0-9]|1[01][0-9]|12[0-8]))?$ ]] && [[ "$cidr" == *:* ]]; then
              allow_v6+=("$cidr")
            else
              printf '%s: invalid AGENT_ALLOW_LAN IP/CIDR entry: %s\n' "${prog}" "$cidr" >&2
              exit 2
            fi
          done

          lan_allow_rules=""
          if [ "''${#allow_v4[@]}" -gt 0 ]; then
            joined_v4=$(IFS=, ; printf '%s' "''${allow_v4[*]}")
            lan_allow_rules+="    ip daddr { ''${joined_v4} } accept"$'\n'
          fi
          if [ "''${#allow_v6[@]}" -gt 0 ]; then
            joined_v6=$(IFS=, ; printf '%s' "''${allow_v6[*]}")
            lan_allow_rules+="    ip6 daddr { ''${joined_v6} } accept"$'\n'
          fi

          nft_rules=$(cat <<EOF
          table inet agent-egress {
            chain output {
              type filter hook output priority filter; policy accept;
              oifname "lo" accept
              ip daddr 169.254.1.1 meta l4proto { tcp, udp } th dport 53 accept
              meta l4proto icmpv6 icmpv6 type { nd-neighbor-solicit, nd-neighbor-advert, nd-router-solicit } accept
          ''${lan_allow_rules}    ip daddr { 0.0.0.0/8, 10.0.0.0/8, 100.64.0.0/10, 169.254.0.0/16, 172.16.0.0/12, 192.0.0.0/24, 192.168.0.0/16, 198.18.0.0/15, 224.0.0.0/4, 240.0.0.0/4 } reject with icmp type admin-prohibited
              ip6 daddr { ::/128, 100::/64, 64:ff9b::0.0.0.0/104, 64:ff9b::10.0.0.0/104, 64:ff9b::100.64.0.0/106, 64:ff9b::127.0.0.0/104, 64:ff9b::169.254.0.0/112, 64:ff9b::172.16.0.0/108, 64:ff9b::192.0.0.0/120, 64:ff9b::192.168.0.0/112, 64:ff9b::198.18.0.0/111, 64:ff9b::224.0.0.0/100, 64:ff9b::240.0.0.0/100, 64:ff9b:1::/48, fc00::/7, fe80::/10, ff00::/8, ::ffff:0.0.0.0/104, ::ffff:10.0.0.0/104, ::ffff:100.64.0.0/106, ::ffff:127.0.0.0/104, ::ffff:169.254.0.0/112, ::ffff:172.16.0.0/108, ::ffff:192.0.0.0/120, ::ffff:192.168.0.0/112, ::ffff:198.18.0.0/111, ::ffff:224.0.0.0/100, ::ffff:240.0.0.0/100 } reject with icmpv6 type admin-prohibited
            }
          }
          EOF
          )

          bwrap_args=(
            --unshare-user
            --uid "$outer_uid"
            --gid "$outer_gid"
            --cap-drop ALL
            --unshare-ipc
            --unshare-pid
            --unshare-uts
            --unshare-cgroup-try
            --die-with-parent
            --new-session
            --clearenv
            --proc /proc
            --dev /dev
            --tmpfs /tmp
            --ro-bind /nix/store /nix/store
            --ro-bind "${pkgs.dash}/bin/dash" /bin/sh
            --ro-bind "${pkgs.coreutils}/bin/env" /usr/bin/env
            --ro-bind-try /run/current-system/sw/bin /run/current-system/sw/bin
            --ro-bind-try "$home_real/.nix-profile/bin" "$home_real/.nix-profile/bin"
            --ro-bind-try "/etc/profiles/per-user/''${USER:-$(id -un)}/bin" "/etc/profiles/per-user/''${USER:-$(id -un)}/bin"
            --ro-bind-try /etc/static/ssl /etc/static/ssl
            --ro-bind-try /etc/static/localtime /etc/static/localtime
            --ro-bind-try /etc/static/zoneinfo /etc/static/zoneinfo
            --ro-bind-try /etc/static/nsswitch.conf /etc/static/nsswitch.conf
            --ro-bind-try /etc/ssl/certs /etc/ssl/certs
            --ro-bind "${agentResolvConf}" /etc/resolv.conf
            --ro-bind-try /etc/hosts /etc/hosts
            --ro-bind-try /etc/passwd /etc/passwd
            --ro-bind-try /etc/group /etc/group
            --ro-bind-try /etc/nsswitch.conf /etc/nsswitch.conf
            --ro-bind-try /etc/localtime /etc/localtime
            --ro-bind-try /etc/zoneinfo /etc/zoneinfo
            --ro-bind-try /run/current-system/sw/lib/locale /run/current-system/sw/lib/locale
            --ro-bind-try "$XDG_CONFIG_HOME/git/config" "$XDG_CONFIG_HOME/git/config"
            --ro-bind-try "$XDG_CONFIG_HOME/git/ignore" "$XDG_CONFIG_HOME/git/ignore"
            --setenv HOME "$home_real"
            --setenv XDG_CONFIG_HOME "$XDG_CONFIG_HOME"
            --setenv XDG_DATA_HOME "$XDG_DATA_HOME"
            --setenv XDG_STATE_HOME "$XDG_STATE_HOME"
            --setenv XDG_CACHE_HOME "$XDG_CACHE_HOME"
            --setenv SSL_CERT_FILE /etc/ssl/certs/ca-bundle.crt
            --setenv NIX_SSL_CERT_FILE /etc/ssl/certs/ca-bundle.crt
            --setenv GIT_OPTIONAL_LOCKS 0
            --bind "$pwd_real" "$pwd_real"
            --chdir "$pwd_real"
          )
          if [ "''${#work_dir_binds[@]}" -gt 0 ]; then
            bwrap_args+=(--setenv XDG_RUNTIME_DIR "$XDG_RUNTIME_DIR" "''${work_dir_binds[@]}")
          fi

          # Explicit environment allowlist (prevents leaking direnv / .env / shell secrets)
          allowed_vars=(
            PATH USER LOGNAME TERM COLORTERM LANG
            LC_ALL LC_CTYPE LC_MESSAGES LC_TIME LC_NUMERIC LC_COLLATE
            EDITOR VISUAL NO_COLOR FORCE_COLOR
          )
          extra_env="${defaultEnvVarsStr} ''${AGENT_ALLOW_ENV:-}"
          extra_env="''${extra_env//,/ }"
          read -r -a extra_env_list <<< "$extra_env"
          for var in "''${extra_env_list[@]}"; do
            case "$var" in
            [A-Za-z_][A-Za-z0-9_]*) allowed_vars+=("$var") ;;
            *)
              printf '%s: invalid AGENT_ALLOW_ENV name: %s\n' "${prog}" "$var" >&2
              exit 2
              ;;
            esac
          done
          for var in "''${allowed_vars[@]}"; do
            if [ -n "''${!var+x}" ]; then
              bwrap_args+=(--setenv "$var" "''${!var}")
            fi
          done
          ${extraEnvFlags}

          # Mount only the agent's own state directories & files
          ${stateDirMounts}
          ${stateFileMounts}

          # Handle hidden entries under $PWD:
          # - .git directories are mounted read-only with hooks & config/config.worktree shadowed
          # - All other hidden files, directories, sockets, FIFOs, and in-tree symlink targets are shadowed
          dotfiles_before=$(mktemp)
          dotfiles_after=$(mktemp)
          session_stamp=""
          session_started=0
          # shellcheck disable=SC2329
          cleanup() {
            if [ "$session_started" -eq 1 ]; then
              # Warn if the agent created new hidden entries (e.g. .helix/languages.toml, .envrc, .pre-commit-config.yaml)
              find "$pwd_real" -mindepth 1 \
                \( -type d \( -name node_modules -o -name target -o -name __pycache__ \) -prune \) -o \
                \( -name '.*' -prune -print \) | LC_ALL=C sort > "$dotfiles_after" || true
              new_dotfiles=$(LC_ALL=C comm -13 "$dotfiles_before" "$dotfiles_after" || true)
              if [ -n "$new_dotfiles" ]; then
                printf '\nWARN (%s): new hidden path(s) created in workspace (inspect before opening in hx/direnv/git):\n%s\n' \
                  "${prog}" "$new_dotfiles" >&2
              fi

              # direnv trusts only the .envrc content, but `use flake` evaluates flake.nix/devShell shellHook
              # unsandboxed on the next `cd`: revoke every ancestor allow when the agent touched Nix env files
              changed_env=$(find "$pwd_real" -mindepth 1 \
                \( -type d \( -name node_modules -o -name target -o -name __pycache__ -o -name '.*' \) -prune \) -o \
                \( \( -type f -o -type l \) \( -name '*.nix' -o -name flake.lock -o -name 'devenv.*' -o -name devshell.toml \) \
                -cnewer "$session_stamp" -print \) 2>/dev/null || true)
              if [ -n "$changed_env" ]; then
                rc_dir="$pwd_real"
                while [ "$rc_dir" != "$home_real" ] && [ "$rc_dir" != / ]; do
                  if [ -f "$rc_dir/.envrc" ]; then
                    direnv deny "$rc_dir/.envrc" 2>/dev/null || true
                    printf '\nWARN (%s): Nix environment file(s) changed, direnv allow revoked for %s (review, then run "direnv allow"):\n%s\n' \
                      "${prog}" "$rc_dir/.envrc" "$changed_env" >&2
                  fi
                  rc_dir=$(dirname -- "$rc_dir")
                done
              fi
            fi
            rm -f "$dotfiles_before" "$dotfiles_after" "$session_stamp"
          }
          trap cleanup EXIT
          # Do not trap INT: Bash's WCE runs EXIT cleanup if the agent dies on SIGINT, while preserving exit 0
          # when an interactive agent catches Ctrl-C (e.g. cancelling a prompt) and exits normally later
          trap 'exit 129' HUP
          trap 'exit 143' TERM

          while IFS= read -r -d "" entry; do
            printf '%s\n' "$entry" >> "$dotfiles_before"
            base=$(basename -- "$entry")
            if [ ! -L "$entry" ] && [ -d "$entry" ] && [ "$base" = ".git" ]; then
              bwrap_args+=(--ro-bind "$entry" "$entry")
              [ ! -L "$entry/hooks" ] && [ -d "$entry/hooks" ] && bwrap_args+=(--ro-bind "${emptyDir}" "$entry/hooks")
              [ ! -L "$entry/config" ] && [ -f "$entry/config" ] && bwrap_args+=(--ro-bind /dev/null "$entry/config")
              [ ! -L "$entry/config.worktree" ] && [ -f "$entry/config.worktree" ] && bwrap_args+=(--ro-bind /dev/null "$entry/config.worktree")
              for subdir in "$entry/modules" "$entry/worktrees"; do
                if [ ! -L "$subdir" ] && [ -d "$subdir" ]; then
                  while IFS= read -r -d "" sub; do
                    [ ! -L "$sub" ] || continue
                    sub_base=$(basename -- "$sub")
                    if [ "$sub_base" = "hooks" ] && [ -d "$sub" ]; then
                      bwrap_args+=(--ro-bind "${emptyDir}" "$sub")
                    elif { [ "$sub_base" = "config" ] || [ "$sub_base" = "config.worktree" ]; } && [ -f "$sub" ]; then
                      bwrap_args+=(--ro-bind /dev/null "$sub")
                    fi
                  done < <(find "$subdir" \( -name hooks -o -name config -o -name config.worktree \) -print0)
                fi
              done
            elif [ -L "$entry" ]; then
              target_real=$(realpath -e "$entry" 2>/dev/null || true)
              case "$target_real" in
              "$pwd_real"/*)
                if [ -d "$target_real" ]; then
                  bwrap_args+=(--ro-bind "${emptyDir}" "$target_real")
                elif [ -f "$target_real" ] || [ -S "$target_real" ] || [ -p "$target_real" ]; then
                  bwrap_args+=(--ro-bind /dev/null "$target_real")
                fi
                ;;
              esac
            elif [ -d "$entry" ]; then
              bwrap_args+=(--ro-bind "${emptyDir}" "$entry")
            elif [ -f "$entry" ] || [ -S "$entry" ] || [ -p "$entry" ]; then
              bwrap_args+=(--ro-bind /dev/null "$entry")
            fi
          done < <(
            find "$pwd_real" -mindepth 1 \
              \( -type d \( -name node_modules -o -name target -o -name __pycache__ \) -prune \) -o \
              \( -name '.*' -prune -print0 \)
          )
          LC_ALL=C sort -o "$dotfiles_before" "$dotfiles_before"
          # Reference time for the direnv check in cleanup() (compared to ctime, which the agent cannot backdate)
          session_stamp=$(mktemp)

          # Apply nftables LAN egress block inside pasta's user+netns (fail-closed) before bwrap drops all capabilities
          session_started=1
          rc=0
          # shellcheck disable=SC2016
          pasta "''${pasta_args[@]}" -- sh -eu -c '
            printf "%s\n" "$1" | nft -f -
            shift
            exec bwrap "$@"
          ' _ "$nft_rules" "''${bwrap_args[@]}" -- "${exe}" "$@" || rc=$?
          exit "$rc"
        '';
      };
  };
}
