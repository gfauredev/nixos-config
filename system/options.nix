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
    trusted-networks = {
      ssids = mkOption {
        type = types.listOf types.str;
        default = [ ];
        example = [ "HomeWiFi" ];
        description = "Trusted Wi-Fi SSIDs (used for Syncthing gating on battery)";
      };
      subnets = mkOption {
        type = types.listOf types.str;
        default = [ ];
        example = [
          "192.168.1.0/24"
          "fd00::/8"
        ];
        description = "Trusted IPv4/IPv6 CIDR subnets allowed to reach local LAN sharing ports (Syncthing, LocalSend)";
      };
      interfaces = mkOption {
        type = types.listOf types.str;
        default = [ ];
        example = [
          "wg0"
          "enp*"
        ];
        description = "Trusted network interface patterns allowed to reach local LAN sharing ports";
      };
    };
  };
}
