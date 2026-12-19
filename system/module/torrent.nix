{
  config,
  lib,
  pkgs,
  ...
}: # Torrent stack (on-demand via `torrent` on desktops; regular loopback+VPN-locked service on servers)
let
  inherit (import ../../lib { inherit lib; }) readScript;
  mkOnDemandService = import ../lib/on-demand.nix { inherit lib pkgs; };
  qbtUser = config.services.qbittorrent.user;
  autobrrUser = "autobrr";
  qbtSession = config.services.qbittorrent.serverConfig.BitTorrent.Session or { };
  qbtDataPaths = lib.unique (
    lib.filter (path: builtins.isString path && lib.hasPrefix "/" path) [
      (qbtSession.DefaultSavePath or null)
      (qbtSession.TempPath or null)
      (qbtSession.TorrentExportDirectory or null)
      (qbtSession.FinishedTorrentExportDirectory or null)
    ]
  );
  # Force torrent-stack DNS directly over configured VPN tunnel DNS (bypassing local Blocky)
  # Short timeout/attempts avoids 10s stalls when falling through to the 2nd/3rd provider's DNS IP
  torrentResolvConf = pkgs.writeText "torrent-resolv.conf" (
    lib.concatMapStrings (ip: "nameserver ${ip}\n") config.torrent.dnsServers
    + "options timeout:1 attempts:1\n"
  );
  inherit (config.torrent) interface;
  allowedVpnIfaces = lib.unique (
    config.torrent.vpnInterfaces ++ lib.optional (interface != null) interface
  );
  # Pinned interface: qBittorrent may only leave through it (no fallback to another VPN when it is down),
  # Autobrr (indexers, RSS, IRC; it cannot bind an interface) keeps every allowed VPN
  vpnIfaceRules = lib.concatStringsSep "\n  " (
    if interface != null then
      [ ''meta skuid "${qbtUser}" oifname "${interface}" accept'' ]
      ++ map (iface: ''meta skuid "${autobrrUser}" oifname "${iface}" accept'') allowedVpnIfaces
    else
      map (
        iface: ''meta skuid { "${qbtUser}", "${autobrrUser}" } oifname "${iface}" accept''
      ) allowedVpnIfaces
  );
  migrateAutobrrState = pkgs.writeShellApplication {
    name = "autobrr-migrate-state";
    runtimeInputs = [ pkgs.coreutils ];
    runtimeEnv.AUTOBRR_USER = autobrrUser;
    text = readScript ./script/autobrr-migrate-state.sh;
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
            Connection.UPnP = lib.mkDefault false;
            WebUI = {
              Address = "127.0.0.1";
              CSRFProtection = true;
              HostHeaderValidation = true;
              LocalHostAuth = true;
            };
          };
          # Re-applied to qBittorrent.conf on every service start by NixOS's ExecStartPre
          BitTorrent = lib.mkIf (interface != null) {
            Session = {
              Interface = interface;
              InterfaceName = interface;
              InterfaceAddress = ""; # Bind dynamically to all addresses on the VPN interface across reconnects
            };
          };
        };
      };
      autobrr = {
        enable = true;
        settings = {
          host = "127.0.0.1";
          port = 7474;
          checkForUpdates = false;
        };
      };
    };

    # Kernel-level VPN killswitch: block all outbound traffic from qbittorrent & autobrr outside configured VPN tunnels
    # On loopback, allow only replies to incoming WebUI connections plus autobrr -> qbittorrent WebUI (blocks DNS:53 & all other localhost services)
    networking.nftables = {
      # Build sandbox /etc/passwd lacks runtime users; substitute distinct numeric UIDs only in the checked copy
      preCheckRuleset = ''
        sed -i 's/"${qbtUser}"/65531/g; s/"${autobrrUser}"/65532/g' ruleset.conf
      '';
      tables.torrent-killswitch = {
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
    };

    systemd.services = {
      # Upstream NixOS qbittorrent module already enables full systemd sandboxing
      # (NoNewPrivileges, PrivateDevices, PrivateUsers, ProtectHome="yes", ProtectKernel*,
      # RestrictNamespaces, RestrictSUIDSGID, LockPersonality, MDWE, CapabilityBoundingSet="");
      # tighten ProtectSystem and PrivateTmp beyond upstream defaults, and bind fail-closed to nftables.service.
      qbittorrent = {
        bindsTo = [ "nftables.service" ];
        after = [ "nftables.service" ];
        serviceConfig = {
          BindReadOnlyPaths = [ "${torrentResolvConf}:/etc/resolv.conf" ];
          InaccessiblePaths = [ "-/run/nscd" ]; # Defense in depth alongside upstream RestrictAddressFamilies (no AF_UNIX)
          # ProtectSystem=strict makes everything else read-only: keep the configured save & temp paths writable
          # ("-": ignored while missing, e.g. before an external disk is mounted)
          ReadWritePaths = [
            config.services.qbittorrent.profileDir
          ]
          ++ map (path: "-${path}") qbtDataPaths;
          ProtectSystem = lib.mkForce "strict";
          PrivateTmp = lib.mkForce true;
        };
      };

      autobrr = {
        bindsTo = [ "nftables.service" ];
        after = [ "nftables.service" ];
        serviceConfig = {
          DynamicUser = lib.mkForce false;
          User = autobrrUser;
          Group = autobrrUser;
          ExecStartPre = lib.mkBefore [ "+${lib.getExe migrateAutobrrState}" ];
          BindReadOnlyPaths = [ "${torrentResolvConf}:/etc/resolv.conf" ];
          # autobrr is a cgo build: glibc would resolve via the host nscd socket (nsncd → Blocky DoH on the
          # physical uplink, as nsncd's UID so the killswitch never sees it), ignoring the VPN resolv.conf above.
          # Force Go's own resolver and cut every path to host-side resolvers (nscd, resolved, avahi, machined).
          Environment = [ "GODEBUG=netdns=go" ];
          InaccessiblePaths = [ "-/run/nscd" ];
          RestrictAddressFamilies = [
            "AF_INET"
            "AF_INET6"
            "AF_NETLINK"
          ];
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
