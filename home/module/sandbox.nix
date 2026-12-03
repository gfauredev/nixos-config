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
  # Shared GUI base module (Wayland, PipeWire, GPU, fonts, locale, timezone, portals, isolated /tmp)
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
        network = true;
        dieWithParent = true;
        sockets = {
          wayland = true;
          pipewire = true; # TODO Ensure explicit consent (portal?) is required for each access
          pulse = true;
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
      dbus.enable = false;

      bubblewrap = {
        network = true;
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
          (sloth.concat' sloth.xdgConfigHome "/git")
        ];
      };
    };
in
{
  lib.sandbox = {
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
  };
}
