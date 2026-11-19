{ lib, ... }:
let
  inherit (lib) mkOption types;
in
{
  options = {
    user-def = mkOption {
      type = types.submodule {
        freeformType = types.attrsOf types.anything;
        options = {
          users = mkOption {
            type = types.attrsOf (types.attrsOf types.anything);
            description = "Per-user NixOS user definitions";
          };
          emails = mkOption {
            type = types.attrsOf types.str;
            description = "Mapping of usernames to email addresses";
          };
          default = mkOption {
            type = types.submodule {
              freeformType = types.attrsOf types.anything;
              options = {
                name = mkOption { type = types.str; };
                home = mkOption { type = types.str; };
                description = mkOption { type = types.str; };
                email = mkOption { type = types.str; };
              };
            };
            description = "Default user definition merged with email";
          };
        };
      };
      description = "System user(s) definition(s)";
    };
  };
}
