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
  };
}
