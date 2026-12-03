{
  lib,
  pkgs,
  ...
}: # On-demand torrent stack (start with `torrent`, auto-stops on logout)
let
  torrent-cmd = pkgs.writeShellScriptBin "torrent" ''
    set -eu
    case "''${1:-on}" in
    on | start)
      exec ${pkgs.systemd}/bin/systemctl --user start torrent-session.service
      ;;
    off | stop)
      exec ${pkgs.systemd}/bin/systemctl --user stop torrent-session.service
      ;;
    status)
      ${pkgs.systemd}/bin/systemctl --user is-active torrent-session.service || true
      ${pkgs.systemd}/bin/systemctl is-active qbittorrent.service autobrr.service || true
      ;;
    *)
      printf 'Usage: torrent [on|off|status]\n' >&2
      exit 2
      ;;
    esac
  '';
in
{
  services = {
    qbittorrent = {
      enable = true;
      webuiPort = 7575;
      serverConfig = {
        LegalNotice.Accepted = true;
        Preferences = {
          WebUI = {
            Address = "127.0.0.1";
            CSRFProtection = true;
            HostHeaderValidation = true;
            LocalHostAuth = true;
          };
          # TODO Tie exclusively to proton VPN if possible
        };
      };
    };
    autobrr = {
      enable = true;
      secretFile = "/var/lib/autobrr-session-secret";
      settings = {
        host = "127.0.0.1";
        port = 7474;
        checkForUpdates = false;
      };
    };
  };

  # Do not start at boot; activate on demand via `torrent` until logout
  systemd = {
    services = {
      qbittorrent.wantedBy = lib.mkForce [ ];
      autobrr.wantedBy = lib.mkForce [ ];
      autobrr-init-secret = {
        description = "Generate Autobrr session secret if missing";
        before = [ "autobrr.service" ];
        requiredBy = [ "autobrr.service" ];
        unitConfig.ConditionPathExists = "!/var/lib/autobrr-session-secret";
        serviceConfig = {
          Type = "oneshot";
          UMask = "0077";
          ExecStart = pkgs.writeShellScript "autobrr-init-secret" ''
            set -eu
            ${pkgs.openssl}/bin/openssl rand -hex 32 > /var/lib/autobrr-session-secret
          '';
        };
      };
    };
    user.services.torrent-session = {
      description = "Run qBittorrent and Autobrr until logout";
      partOf = [ "graphical-session.target" ];
      serviceConfig = {
        Type = "oneshot";
        RemainAfterExit = true;
        ExecStart = "${pkgs.systemd}/bin/systemctl start qbittorrent.service autobrr.service";
        ExecStop = "${pkgs.systemd}/bin/systemctl stop qbittorrent.service autobrr.service";
      };
    };
  };

  security.polkit.extraConfig = ''
    polkit.addRule(function(action, subject) {
      if (
        action.id == "org.freedesktop.systemd1.manage-units" &&
        (action.lookup("unit") == "qbittorrent.service" || action.lookup("unit") == "autobrr.service") &&
        subject.isInGroup("wheel")
      ) {
        if (action.lookup("verb") == "stop" || (subject.active && subject.local)) {
          return polkit.Result.YES;
        }
      }
    });
  '';

  environment.systemPackages = [ torrent-cmd ];
}
