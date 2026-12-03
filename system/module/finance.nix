{
  config,
  lib,
  pkgs,
  pkgs-unstable,
  ...
}: # On-demand local Actual Budget + Caddy HTTPS proxy (start with `finance`, auto-stops on logout)
let
  finance-cmd = pkgs.writeShellScriptBin "finance" ''
    set -eu
    case "''${1:-on}" in
    on | start)
      exec ${pkgs.systemd}/bin/systemctl --user start finance-session.service
      ;;
    off | stop)
      exec ${pkgs.systemd}/bin/systemctl --user stop finance-session.service
      ;;
    status)
      ${pkgs.systemd}/bin/systemctl --user is-active finance-session.service || true
      ${pkgs.systemd}/bin/systemctl is-active actual.service caddy.service || true
      ;;
    *)
      printf 'Usage: finance [on|off|status]\n' >&2
      exit 2
      ;;
    esac
  '';
in
{
  services = {
    actual = {
      enable = true; # Finances software (needs HTTPS for Bank Sync)
      package = pkgs-unstable.actual-server;
      settings = {
        hostname = "127.0.0.1";
        port = 3000;
      };
    };
    caddy = {
      enable = true; # Local HTTPS reverse proxy (Bank Sync)
      enableReload = false; # Fully restart instead, reload needs admin API
      globalConfig = ''
        admin off
        default_bind 127.0.0.1 ::1
      '';
      virtualHosts."actual.localhost".extraConfig = ''
        bind 127.0.0.1 ::1
        tls internal
        reverse_proxy 127.0.0.1:${toString config.services.actual.settings.port}
      '';
    };
  };

  # Do not start at boot; activate on demand via `finance` until logout
  systemd = {
    services = {
      actual.wantedBy = lib.mkForce [ ];
      caddy.wantedBy = lib.mkForce [ ];
    };
    user.services.finance-session = {
      description = "Run Actual Budget and Caddy reverse proxy until logout";
      partOf = [ "graphical-session.target" ];
      serviceConfig = {
        Type = "oneshot";
        RemainAfterExit = true;
        ExecStart = "${pkgs.systemd}/bin/systemctl start actual.service caddy.service";
        ExecStop = "${pkgs.systemd}/bin/systemctl stop actual.service caddy.service";
      };
    };
  };

  security.polkit.extraConfig = ''
    polkit.addRule(function(action, subject) {
      if (
        action.id == "org.freedesktop.systemd1.manage-units" &&
        (action.lookup("unit") == "actual.service" || action.lookup("unit") == "caddy.service") &&
        subject.isInGroup("wheel")
      ) {
        if (action.lookup("verb") == "stop" || (subject.active && subject.local)) {
          return polkit.Result.YES;
        }
      }
    });
  '';

  # Remind to trust Caddy's local root CA in private config (NixOS sandbox prevents Caddy from auto-installing it)
  system.activationScripts.caddy-ca-hint.text = ''
    caddy_ca="/var/lib/caddy/.local/share/caddy/pki/authorities/local/root.crt"
    if [ -f "$caddy_ca" ] && ! grep -q "Caddy Local Authority" /etc/ssl/certs/ca-bundle.crt 2>/dev/null; then
      printf '\nINFO: Caddy internal CA is not yet trusted system-wide (needed for https://actual.localhost).\n' >&2
      printf '  Add its root.crt to security.pki.certificates in system config flake:\n' >&2
      printf '  sudo cat %s\n\n' "$caddy_ca" >&2
    fi
  '';

  environment.systemPackages = [ finance-cmd ];
}
