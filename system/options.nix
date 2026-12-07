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
    filesystem.execHomeDirs = mkOption {
      type = types.listOf types.str;
      default = [ ];
      description = "Relative directories inside each user's home bind-mounted with exec over noexec /home";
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
      ssids = mkOption {
        type = types.listOf types.str;
        default = [ ];
        example = [ "HomeWiFi" ];
        description = "Optional trusted Wi-Fi SSIDs for Syncthing gating (prefer uuids for authenticated profile matching)";
      };
      subnets = mkOption {
        type = types.listOf types.str;
        default = [ ];
        example = [ "fd00::/8" ];
        description = "Optional trusted IPv4/IPv6 CIDR subnets allowed to reach local LAN sharing ports (prefer uuids/interfaces over RFC1918 subnets)";
      };
      interfaces = mkOption {
        type = types.listOf (types.strMatching "^[a-zA-Z0-9._*-]+$");
        default = [ ];
        example = [
          "wg0"
          "enp*"
        ];
        description = "Trusted network interface patterns allowed to reach local LAN sharing ports and Syncthing";
      };
    };
  };
}
