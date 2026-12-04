{
  config,
  lib,
  pkgs,
  ...
}: # Torrent stack (on-demand via `torrent` on desktops; regular loopback+VPN-locked service on servers)
let
  mkOnDemandService = import ../lib/on-demand.nix { inherit lib pkgs; };
  qbtUser = config.services.qbittorrent.user;
in
lib.mkMerge [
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

    # Kernel-level VPN killswitch: block all outbound traffic from qbittorrent outside VPN tunnels
    # Also block loopback port 53 so qbittorrent cannot bounce tracker DNS through local Blocky when VPN is down
    networking.nftables.tables.qbittorrent-killswitch = {
      family = "inet";
      content = ''
        chain output {
          type filter hook output priority filter; policy accept;
          meta skuid "${qbtUser}" oifname "lo" meta l4proto { tcp, udp } th dport 53 drop
          meta skuid "${qbtUser}" oifname "lo" accept
          meta skuid "${qbtUser}" oifname "wg*" accept
          meta skuid "${qbtUser}" oifname "proton*" accept
          meta skuid "${qbtUser}" oifname "tun*" accept
          meta skuid "${qbtUser}" oifname "awg*" accept
          meta skuid "${qbtUser}" oifname "amn*" accept
          meta skuid "${qbtUser}" oifname "mullvad*" accept
          meta skuid "${qbtUser}" drop
        }
      '';
    };

    # Force qbittorrent DNS queries directly out the VPN tunnel (bypassing local Blocky on 127.0.0.1:53)
    systemd.services.qbittorrent.serviceConfig.BindReadOnlyPaths = [
      "${pkgs.writeText "qbittorrent-resolv.conf" ''
        nameserver 194.242.2.2
        nameserver 86.54.11.100
      ''}:/etc/resolv.conf"
    ];

    systemd.services.autobrr-init-secret = {
      description = "Generate Autobrr session secret if missing";
      before = [ "autobrr.service" ];
      requiredBy = [ "autobrr.service" ];
      unitConfig.ConditionPathExists = "!/var/lib/autobrr-session-secret";
      serviceConfig = {
        Type = "oneshot";
        UMask = "0077";
        ExecStart = lib.getExe (
          pkgs.writeShellApplication {
            name = "autobrr-init-secret";
            runtimeInputs = [
              pkgs.coreutils
              pkgs.openssl
            ];
            text = ''
              tmp=$(mktemp /var/lib/autobrr-session-secret.XXXXXX)
              trap 'rm -f "$tmp"' EXIT
              openssl rand -hex 32 > "$tmp"
              chmod 0600 "$tmp"
              mv -f "$tmp" /var/lib/autobrr-session-secret
              trap - EXIT
            '';
          }
        );
      };
    };
  }
  (mkOnDemandService {
    name = "torrent";
    units = [
      "qbittorrent.service"
      "autobrr.service"
    ];
    description = "Run qBittorrent and Autobrr until logout";
    onDemand = !config.isServer;
  })
]
