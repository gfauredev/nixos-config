{ lib, ... }:
let
  inherit (lib) mkOption types;
in
{
  options = {
    isServer = mkOption {
      type = types.bool;
      default = false;
      description = "Whether this host is a headless server (disables GUI-tied on-demand wrappers)";
    };
    user-def = mkOption {
      type = types.submodule {
        freeformType = types.attrsOf types.anything;
        options = {
          users = mkOption {
            type = types.attrsOf (types.attrsOf types.anything);
            description = "Per-user NixOS user definitions";
          };
          users-extended = mkOption {
            type = types.attrsOf (
              types.submodule {
                freeformType = types.attrsOf types.anything;
                options = {
                  name = mkOption { type = types.str; };
                  home = mkOption { type = types.str; };
                  description = mkOption { type = types.str; };
                  email = mkOption { type = types.str; };
                };
              }
            );
            description = "Per-user definitions extended with Home Manager fields (email, etc.)";
          };
        };
      };
      description = "System user(s) definition(s)";
    };
    filesystem = {
      espDevice = mkOption {
        type = types.str;
        default = "/dev/nvme0n1p1";
        description = "EFI System Partition (/boot) block device path (prefer /dev/disk/by-uuid/...)";
      };
      luksDevice = mkOption {
        type = types.str;
        default = "/dev/nvme0n1p2";
        description = "Encrypted LUKS root partition block device path (prefer /dev/disk/by-uuid/...)";
      };
      cryptrootDevice = mkOption {
        type = types.str;
        default = "/dev/mapper/cryptroot";
        description = "Decrypted Btrfs root filesystem device path (prefer /dev/disk/by-uuid/...)";
      };
      execHomeDirs = mkOption {
        type = types.listOf types.str;
        default = [ ];
        description = "Relative directories inside each user's home bind-mounted with exec over noexec /home";
      };
      impermanence = {
        enable = mkOption {
          type = types.bool;
          default = false;
          description = "Enable root (/) impermanence with Btrfs subvolume rollback on boot (keeps /home persistent); opt-in per host";
        };
        persistPath = mkOption {
          type = types.str;
          default = "/persist";
          description = "Mountpoint for the persistent Btrfs subvolume backing opt-in root state";
        };
        oldRootsDays = mkOption {
          type = types.ints.positive;
          default = 30;
          description = "Number of days to keep archived previous root Btrfs subvolumes under old_roots/";
        };
      };
    };
    torrent = {
      interface = mkOption {
        type = types.nullOr (types.strMatching "^[a-zA-Z0-9._-]+$");
        default = null;
        example = "wg0-mullvad";
        description = "Exact VPN network interface name to bind qBittorrent BitTorrent traffic to across restarts (null = rely on nftables torrent-killswitch only)";
      };
      vpnInterfaces = mkOption {
        type = types.listOf (types.strMatching "^[a-zA-Z0-9._-]+[*]?$");
        default = [
          "proton*"
          "wg0-mullvad"
          "wg-mullvad*"
          "mullvad*"
          "awg*"
          "amn*"
        ];
        example = [
          "proton*"
          "wg-torrent"
        ];
        description = "VPN interface patterns (exact or trailing * prefix for nftables) allowed for outbound qBittorrent/Autobrr traffic in torrent-killswitch";
      };
      dnsServers = mkOption {
        type = types.listOf (types.strMatching "^[0-9a-fA-F:.]+$");
        default = [
          "10.2.0.1"
          "10.8.8.1"
          "10.64.0.1"
        ];
        example = [
          "10.64.0.1"
        ];
        description = "DNS server IPs written to the isolated torrent-stack resolv.conf (routed strictly inside the VPN tunnel; override to a single VPN DNS IP in private config)";
      };
    };
    dns.privateDomains = mkOption {
      type = types.listOf (types.strMatching "^[a-zA-Z0-9.-]+$");
      default = [ ];
      example = [
        "corp.example.com"
        "home.example.net"
      ];
      description = "Additional private/VPN split-DNS domains routed directly to per-link systemd-resolved instead of public DoH";
    };
    trusted-networks = {
      uuids = mkOption {
        type = types.listOf (
          types.strMatching "^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$"
        );
        default = [ ];
        example = [ "550e8400-e29b-41d4-a716-446655440000" ];
        description = "Trusted NetworkManager connection UUIDs (dynamically allow LAN sharing ports and start Syncthing)";
      };
      subnets = mkOption {
        type = types.listOf (types.strMatching "^[0-9a-fA-F:.]+/[0-9]{1,3}$");
        default = [ ];
        example = [ "fd00::/8" ];
        description = "Optional trusted IPv4/IPv6 CIDR subnets allowed to reach local LAN sharing ports (prefer uuids/interfaces over RFC1918 subnets)";
      };
      interfaces = mkOption {
        type = types.listOf (types.strMatching "^[a-zA-Z0-9._-]+[*]?$");
        default = [ ];
        example = [
          "wg0"
          "tailscale0"
        ];
        description = "Trusted virtual/VPN network interface patterns allowed to reach local LAN sharing ports and Syncthing (avoid wildcard physical NICs like enp*)";
      };
    };
  };
}
