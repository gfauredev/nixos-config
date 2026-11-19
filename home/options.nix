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
        default = "${config.user.home}/.nix-config";
        description = "Configuration Flake repository full path";
      };
      dev-templates = mkOption {
        type = types.str; # Hardcoded in config.nu
        default = "${config.user.home}/author/initDevEnv.large/main";
        description = "Dev environments templates Flake repository full path";
      };
    };
}
