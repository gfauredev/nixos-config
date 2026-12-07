{
  config,
  lib,
  pkgs,
  ...
}: # Torrent stack (on-demand via `torrent` on desktops; regular loopback+VPN-locked service on servers)
let
  mkOnDemandService = import ../lib/on-demand.nix { inherit lib pkgs; };
  qbtUser = config.services.qbittorrent.user;
  autobrrUser = "autobrr";
  # Force torrent-stack DNS directly over Proton VPN's internal tunnel DNS (bypassing local Blocky)
  torrentResolvConf = pkgs.writeText "torrent-resolv.conf" ''
    nameserver 10.2.0.1
    nameserver 10.8.8.1
  '';
  migrateAutobrrState = pkgs.writeShellApplication {
    name = "autobrr-migrate-state";
    runtimeInputs = [ pkgs.coreutils ];
    text = ''
      # Seamlessly migrate legacy DynamicUser state symlink to static autobrr user
      if [ -L /var/lib/autobrr ] && [ -d /var/lib/private/autobrr ]; then
        rm -f /var/lib/autobrr
        mv /var/lib/private/autobrr /var/lib/autobrr
        chown -R ${autobrrUser}:${autobrrUser} /var/lib/autobrr
      fi
      # Upstream autobrr module writes config.toml under /var/lib/private/autobrr/config.toml via tmpfiles
      if [ -e /var/lib/private/autobrr/config.toml ]; then
        install -d -m 0700 -o ${autobrrUser} -g ${autobrrUser} /var/lib/autobrr
        ln -sfn "$(readlink -f /var/lib/private/autobrr/config.toml)" /var/lib/autobrr/config.toml
      fi
    '';
  };
in
lib.mkMerge [
  {
    # Pin a static user for autobrr so nftables can match its UID at boot even while on-demand
    users.users.${autobrrUser} = {
      isSystemUser = true;
      group = autobrrUser;
    };
    users.groups.${autobrrUser} = { };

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

    # Kernel-level VPN killswitch: block all outbound traffic from qbittorrent & autobrr outside VPN tunnels
    # Also block loopback port 53 so neither service can bounce tracker DNS through local Blocky when VPN is down
    networking.nftables.tables.torrent-killswitch = {
      family = "inet";
      content = ''
        chain output {
          type filter hook output priority filter; policy accept;
          meta skuid { "${qbtUser}", "${autobrrUser}" } oifname "lo" meta l4proto { tcp, udp } th dport 53 drop
          meta skuid { "${qbtUser}", "${autobrrUser}" } oifname "lo" accept
          meta skuid { "${qbtUser}", "${autobrrUser}" } oifname "wg*" accept
          meta skuid { "${qbtUser}", "${autobrrUser}" } oifname "proton*" accept
          meta skuid { "${qbtUser}", "${autobrrUser}" } oifname "tun*" accept
          meta skuid { "${qbtUser}", "${autobrrUser}" } oifname "awg*" accept
          meta skuid { "${qbtUser}", "${autobrrUser}" } oifname "amn*" accept
          meta skuid { "${qbtUser}", "${autobrrUser}" } oifname "mullvad*" accept
          meta skuid { "${qbtUser}", "${autobrrUser}" } drop
        }
      '';
    };

    systemd.services = {
      qbittorrent.serviceConfig = {
        BindReadOnlyPaths = [ "${torrentResolvConf}:/etc/resolv.conf" ];
        ReadWritePaths = [ config.services.qbittorrent.profileDir ];
        ProtectSystem = lib.mkForce "strict";
        PrivateTmp = lib.mkForce true;
      };

      autobrr.serviceConfig = {
        DynamicUser = lib.mkForce false;
        User = autobrrUser;
        Group = autobrrUser;
        ExecStartPre = lib.mkBefore [ "+${lib.getExe migrateAutobrrState}" ];
        BindReadOnlyPaths = [ "${torrentResolvConf}:/etc/resolv.conf" ];
        NoNewPrivileges = true;
        ProtectSystem = "strict";
        ProtectHome = true;
        PrivateTmp = true;
        PrivateDevices = true;
        ProtectKernelTunables = true;
        ProtectKernelModules = true;
        ProtectKernelLogs = true;
        ProtectControlGroups = true;
        ProtectClock = true;
        ProtectHostname = true;
        RestrictNamespaces = true;
        RestrictRealtime = true;
        RestrictSUIDSGID = true;
        LockPersonality = true;
        MemoryDenyWriteExecute = true;
        CapabilityBoundingSet = "";
        SystemCallArchitectures = "native";
      };

      autobrr-init-secret = {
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
