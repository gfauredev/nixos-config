{ lib, config, ... }:
{
  options =
    let
      inherit (lib) mkOption types;
    in
    {
      user = mkOption {
        type = types.submodule {
          freeformType = types.attrsOf types.anything;
          options = {
            name = mkOption {
              type = types.str;
              description = "Login username";
            };
            home = mkOption {
              type = types.str;
              description = "User home directory path";
            };
            description = mkOption {
              type = types.str;
              description = "Full name / display description";
            };
            email = mkOption {
              type = types.str;
              description = "Primary email address";
            };
          };
        };
        description = "Home user definition (including email…)";
      };
      location = mkOption {
        type = types.str;
        default = "${config.user.home}/.nix-flake";
        description = "Configuration Flake repository full path";
      };
      publicLocation = mkOption {
        type = types.str;
        default = config.location;
        description = "Public configuration flake path (override to \"\${config.location}/public\" in private flake)";
      };
      dev-templates = mkOption {
        type = types.str;
        default = "${config.user.home}/.nix-env";
        description = "Dev environments templates Flake repository full path";
      };
      sync = {
        default-devices = mkOption {
          type = types.listOf types.str;
          default = [ ];
          description = "Devices with which to sync";
        };
      };
    };
}
