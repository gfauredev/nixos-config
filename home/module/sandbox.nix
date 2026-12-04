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

  # Shared CLI base module (isolated $HOME: only current working directory + explicit app state dirs)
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
        bind.rw = [
          (sloth.env "PWD")
        ];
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

    # Hardened Bubblewrap sandbox for AI coding agents:
    # - Refuses launch unless $PWD is >= 2 levels below $HOME and has NO hidden path component
    # - Blocks access to ALL hidden files and directories anywhere inside $PWD (shadowed read-only)
    # - Isolates $HOME to only the agent's own explicit state directories
    mkAgent =
      {
        package,
        stateDirs ? [ ],
      }:
      let
        exe = lib.getExe package;
        prog = builtins.baseNameOf exe;
        stateDirMounts = lib.concatMapStringsSep "\n" (dir: ''
          mkdir -p ${dir}
          bwrap_args+=(--bind ${dir} ${dir})
        '') stateDirs;
      in
      pkgs.writeShellApplication {
        name = prog;
        runtimeInputs = [
          pkgs.bubblewrap
          pkgs.coreutils
          pkgs.findutils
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

          export XDG_CONFIG_HOME="''${XDG_CONFIG_HOME:-$home_real/.config}"
          export XDG_DATA_HOME="''${XDG_DATA_HOME:-$home_real/.local/share}"
          export XDG_STATE_HOME="''${XDG_STATE_HOME:-$home_real/.local/state}"
          export XDG_CACHE_HOME="''${XDG_CACHE_HOME:-$home_real/.cache}"

          bwrap_args=(
            --unshare-user-try
            --unshare-ipc
            --unshare-pid
            --unshare-uts
            --unshare-cgroup-try
            --die-with-parent
            --new-session
            --proc /proc
            --dev /dev
            --tmpfs /tmp
            --ro-bind /nix/store /nix/store
            --ro-bind "${pkgs.dash}/bin/dash" /bin/sh
            --ro-bind "${pkgs.coreutils}/bin/env" /usr/bin/env
            --ro-bind-try /etc/static /etc/static
            --ro-bind-try /etc/ssl/certs /etc/ssl/certs
            --ro-bind-try /etc/resolv.conf /etc/resolv.conf
            --ro-bind-try /etc/hosts /etc/hosts
            --ro-bind-try /etc/passwd /etc/passwd
            --ro-bind-try /etc/group /etc/group
            --ro-bind-try /etc/nsswitch.conf /etc/nsswitch.conf
            --ro-bind-try /etc/localtime /etc/localtime
            --ro-bind-try /etc/zoneinfo /etc/zoneinfo
            --ro-bind-try /run/current-system/sw/lib/locale /run/current-system/sw/lib/locale
            --ro-bind-try "$XDG_CONFIG_HOME/git/config" "$XDG_CONFIG_HOME/git/config"
            --ro-bind-try "$XDG_CONFIG_HOME/git/ignore" "$XDG_CONFIG_HOME/git/ignore"
            --setenv SSL_CERT_FILE /etc/ssl/certs/ca-bundle.crt
            --setenv NIX_SSL_CERT_FILE /etc/ssl/certs/ca-bundle.crt
            --bind "$pwd_real" "$pwd_real"
            --chdir "$pwd_real"
          )

          # Mount only the agent's own state directories
          ${stateDirMounts}

          # Shadow ALL hidden files and directories anywhere under $PWD (read-only empty / /dev/null)
          while IFS= read -r -d "" entry; do
            if [ -L "$entry" ]; then
              continue
            elif [ -d "$entry" ]; then
              bwrap_args+=(--ro-bind "${emptyDir}" "$entry")
            elif [ -f "$entry" ]; then
              bwrap_args+=(--ro-bind /dev/null "$entry")
            fi
          done < <(find "$pwd_real" -mindepth 1 -name '.*' -prune -print0)

          exec bwrap "''${bwrap_args[@]}" -- "${exe}" "$@"
        '';
      };
  };
}
