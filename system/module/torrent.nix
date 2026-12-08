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
  # Force torrent-stack DNS directly over configured VPN tunnel DNS (bypassing local Blocky)
  torrentResolvConf = pkgs.writeText "torrent-resolv.conf" (
    lib.concatMapStrings (ip: "nameserver ${ip}\n") config.torrent.dnsServers
  );
  vpnIfaceRules = lib.concatMapStringsSep "\n" (
    iface: ''meta skuid { "${qbtUser}", "${autobrrUser}" } oifname "${iface}" accept''
  ) config.torrent.vpnInterfaces;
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
        target=$(readlink -f /var/lib/private/autobrr/config.toml)
        case "$target" in
        /nix/store/*)
          ln -sfn "$target" /var/lib/autobrr/config.toml
          ;;
        *)
          # /var/lib/private is 0700 root:root; copy regular files so user autobrr can read them
          install -m 0600 -o ${autobrrUser} -g ${autobrrUser} "$target" /var/lib/autobrr/config.toml
          ;;
        esac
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

    # Kernel-level VPN killswitch: block all outbound traffic from qbittorrent & autobrr outside configured VPN tunnels
    # On loopback, allow only replies to incoming WebUI connections plus autobrr -> qbittorrent WebUI (blocks DNS:53 & all other localhost services)
    networking.nftables.tables.torrent-killswitch = {
      family = "inet";
      content = ''
        chain output {
          type filter hook output priority filter; policy accept;
          meta skuid { "${qbtUser}", "${autobrrUser}" } oifname "lo" ct state established,related accept
          meta skuid "${autobrrUser}" oifname "lo" tcp dport ${toString config.services.qbittorrent.webuiPort} accept
          meta skuid { "${qbtUser}", "${autobrrUser}" } oifname "lo" drop
        ${vpnIfaceRules}
          meta skuid { "${qbtUser}", "${autobrrUser}" } drop
        }
      '';
    };

    systemd.services = {
      # Upstream NixOS qbittorrent module already enables full systemd sandboxing
      # (NoNewPrivileges, PrivateDevices, PrivateUsers, ProtectHome="yes", ProtectKernel*,
      # RestrictNamespaces, RestrictSUIDSGID, LockPersonality, MDWE, CapabilityBoundingSet="");
      # tighten ProtectSystem and PrivateTmp beyond upstream defaults.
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
        StateDirectoryMode = "0700";
        UMask = "0077";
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
