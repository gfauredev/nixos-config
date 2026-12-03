{
  lib,
  pkgs,
  nixpak,
  ...
}: # Declarative Bubblewrap sandboxing helpers via NixPak
let
  mkNixPak = nixpak.lib.nixpak {
    inherit lib pkgs;
  };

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

  # Extra read-only / secret-masking rules for AI coding agents inside $PWD
  agentBase =
    { sloth, ... }:
    {
      bubblewrap.bind.ro = [
        # Prevent prompt-injected agents from installing malicious git hooks or altering git config
        (sloth.concat' (sloth.env "PWD") "/.git/hooks")
        (sloth.concat' (sloth.env "PWD") "/.git/config")
        # Shadow sensitive env files with /dev/null only when present (set by pre-flight wrapper)
        [
          (sloth.envOr "NIXPAK_MASK_DOTENV" "/nonexistent")
          (sloth.concat' (sloth.env "PWD") "/.env")
        ]
        [
          (sloth.envOr "NIXPAK_MASK_ENVLOCAL" "/nonexistent")
          (sloth.concat' (sloth.env "PWD") "/.env.local")
        ]
        [
          (sloth.envOr "NIXPAK_MASK_ENVRC" "/nonexistent")
          (sloth.concat' (sloth.env "PWD") "/.envrc")
        ]
      ];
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

    # Hardened CLI sandbox for coding agents: refuses $HOME, top-level ~/*, and ~/.nix-flake,
    # makes .git/hooks & .git/config read-only, and masks .env / .env.local / .envrc
    mkAgent =
      module:
      let
        sandboxed =
          (mkNixPak {
            config.imports = [
              cliBase
              agentBase
              module
            ];
          }).config.env;
        prog = builtins.baseNameOf (lib.getExe sandboxed);
      in
      pkgs.writeShellApplication {
        name = prog;
        runtimeInputs = [ pkgs.coreutils ];
        text = ''
          pwd_real=$(realpath -e "$PWD")
          home_real=$(realpath -e "$HOME")

          case "$pwd_real" in
          "$home_real/.nix-flake" | "$home_real/.nix-flake"/*)
            printf '%s: refusing to run inside %s/.nix-flake\n' "${prog}" "$home_real" >&2
            exit 1
            ;;
          "$home_real"/*/*) ;;
          *)
            printf '%s: refusing to run in %s (must be at least two levels below %s, e.g. ~/author/project)\n' \
              "${prog}" "$pwd_real" "$home_real" >&2
            exit 1
            ;;
          esac

          if [ -e "$pwd_real/.env" ]; then export NIXPAK_MASK_DOTENV=/dev/null; fi
          if [ -e "$pwd_real/.env.local" ]; then export NIXPAK_MASK_ENVLOCAL=/dev/null; fi
          if [ -e "$pwd_real/.envrc" ]; then export NIXPAK_MASK_ENVRC=/dev/null; fi

          exec "${lib.getExe sandboxed}" "$@"
        '';
      };
  };
}
