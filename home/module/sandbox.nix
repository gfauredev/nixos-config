{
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
      prog = builtins.baseNameOf (lib.getExe pkg);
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

  # Shared GUI base module (Wayland, GPU, fonts, locale, timezone, portals, isolated /tmp)
  # Audio sockets default to false (opt-in per app); network is overridable via mkDefault
  guiBase =
    { sloth, ... }:
    {
      gpu.enable = true;
      fonts.enable = true;
      locale.enable = true;
      timeZone.enable = true;
      etc.sslCertificates.enable = true;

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
        dieWithParent = true;
        sockets = {
          wayland = true;
          pipewire = lib.mkDefault false;
          pulse = lib.mkDefault false;
        };
        tmpfs = [
          "/tmp"
          "/dev/shm"
        ];
        bind.ro = [
          "/etc/ssl/certs" # Include host-trusted CAs (e.g. Caddy local root CA)
          "/run/current-system/sw/share/icons"
          "/run/current-system/sw/share/themes"
          (sloth.concat' sloth.xdgConfigHome "/fontconfig")
          (sloth.concat' sloth.xdgConfigHome "/gtk-3.0")
          (sloth.concat' sloth.xdgConfigHome "/gtk-4.0")
          (sloth.concat' sloth.xdgConfigHome "/dconf")
        ];
        env = {
          GTK_USE_PORTAL = "1";
          NIXOS_OZONE_WL = "1";
          XDG_CURRENT_DESKTOP = "Hyprland";
        };
      };
    };

  # Shared CLI base module (isolated $HOME: only explicit app state dirs; CWD binding is opt-in per app)
  cliBase =
    { sloth, ... }:
    {
      locale.enable = true;
      timeZone.enable = true;
      etc.sslCertificates.enable = true;
      dbus.enable = lib.mkDefault false;

      bubblewrap = {
        network = lib.mkDefault true;
        dieWithParent = true;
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
          "/etc/ssl/certs"
          "/etc/passwd"
          "/etc/group"
          "/etc/nsswitch.conf"
          # Only expose non-secret git config & ignore (never credential files)
          (sloth.concat' sloth.xdgConfigHome "/git/config")
          (sloth.concat' sloth.xdgConfigHome "/git/ignore")
        ];
      };
    };

  # resolv.conf inside pasta-isolated agent sandboxes (routes DNS via pasta --dns-forward to host Blocky)
  agentResolvConf = pkgs.writeText "agent-resolv.conf" ''
    nameserver 169.254.1.1
    options edns0 timeout:6 attempts:2
  '';
in
{
  lib.sandbox = {
    inherit wrapFlags;

    mkGui =
      module:
      (mkNixPak {
        config.imports = [
          guiBase
          module
        ];
      }).config.env;

    mkCli =
      module:
      (mkNixPak {
        config.imports = [
          cliBase
          module
        ];
      }).config.env;

    # Hardened Bubblewrap + pasta sandbox for AI coding agents:
    # - Refuses launch unless $PWD is >= 2 levels below $HOME and has NO hidden path component
    # - Shadows ALL hidden files, directories, and in-tree symlinks inside $PWD
    # - Clears environment (--clearenv) with an explicit allowlist (override via allowedEnvVars / AGENT_ALLOW_ENV)
    # - Blocks host localhost by default via pasta (opt-in host ports via allowLocalPorts / AGENT_ALLOW_PORTS, e.g. AGENT_ALLOW_PORTS=8080)
    # - Isolates $HOME to only the agent's own explicit state directories
    mkAgent =
      {
        package,
        stateDirs ? [ ],
        allowLocalPorts ? [ ],
        allowedEnvVars ? [ ],
      }:
      let
        exe = lib.getExe package;
        prog = builtins.baseNameOf exe;
        stateDirMounts = lib.concatMapStringsSep "\n" (dir: ''
          mkdir -p ${dir}
          bwrap_args+=(--bind ${dir} ${dir})
        '') stateDirs;
        defaultPortsStr = lib.concatMapStringsSep " " toString allowLocalPorts;
        defaultEnvVarsStr = lib.concatStringsSep " " allowedEnvVars;
      in
      pkgs.writeShellApplication {
        name = prog;
        runtimeInputs = [
          pkgs.bubblewrap
          pkgs.coreutils
          pkgs.findutils
          pkgs.passt
        ];
        text = ''
          pwd_real=$(realpath -e "$PWD")
          home_real=$(realpath -e "$HOME")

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

          XDG_CONFIG_HOME="''${XDG_CONFIG_HOME:-$home_real/.config}"
          XDG_DATA_HOME="''${XDG_DATA_HOME:-$home_real/.local/share}"
          XDG_STATE_HOME="''${XDG_STATE_HOME:-$home_real/.local/state}"
          XDG_CACHE_HOME="''${XDG_CACHE_HOME:-$home_real/.cache}"

          # Isolate network via pasta: host localhost is blocked by default; opt-in ports via AGENT_ALLOW_PORTS="8080,3000"
          pasta_args=(
            --quiet
            --config-net
            --no-pidns
            --map-host-loopback none
            --map-guest-addr none
            --dns-forward 169.254.1.1
            -t none
            -u none
            -U none
          )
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
            pasta_args+=(-T "$port")
            has_ports=1
          done
          if [ "$has_ports" -eq 0 ]; then
            pasta_args+=(-T none)
          fi

          bwrap_args=(
            --unshare-user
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
            --ro-bind-try /etc/static /etc/static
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
            --bind "$pwd_real" "$pwd_real"
            --chdir "$pwd_real"
          )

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

          # Mount only the agent's own state directories
          ${stateDirMounts}

          # Shadow ALL hidden files, directories, and in-tree symlinks anywhere under $PWD
          while IFS= read -r -d "" entry; do
            if [ -L "$entry" ]; then
              target_real=$(realpath -e "$entry" 2>/dev/null || true)
              case "$target_real" in
              "$pwd_real" | "$pwd_real"/*)
                if [ -d "$target_real" ]; then
                  bwrap_args+=(--ro-bind "${emptyDir}" "$target_real")
                elif [ -f "$target_real" ]; then
                  bwrap_args+=(--ro-bind /dev/null "$target_real")
                fi
                ;;
              esac
            elif [ -d "$entry" ]; then
              bwrap_args+=(--ro-bind "${emptyDir}" "$entry")
            elif [ -f "$entry" ]; then
              bwrap_args+=(--ro-bind /dev/null "$entry")
            fi
          done < <(find "$pwd_real" -mindepth 1 -name '.*' -prune -print0)

          exec pasta "''${pasta_args[@]}" -- bwrap "''${bwrap_args[@]}" -- "${exe}" "$@"
        '';
      };
  };
}
