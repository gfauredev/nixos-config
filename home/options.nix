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
        type = types.submodule {
          freeformType = types.attrsOf types.anything;
          options = {
            root = mkOption {
              type = types.str;
              default = "${config.user.home}/author/configureNix";
              description = "Dir from which both public and private Nix configurations are editable full path";
            };
            private = mkOption {
              type = types.str;
              default = "${config.location.root}/private";
              description = "Private Nix configurations flake repository full path";
            };
            public = mkOption {
              type = types.str;
              default = "${config.location.root}/public";
              description = "Public Nix configurations flake repository full path";
            };
          };
        };
      };
      dev-templates = mkOption {
        type = types.str;
        default = "${config.location.public}/dev-templates";
        description = "Dev environments templates Flake repository full path";
      };
      sync = {
        default-devices = mkOption {
          type = types.listOf types.str;
          default = [ ];
          description = "Devices with which to sync";
        };
        ignore-patterns = mkOption {
          type = types.listOf types.str;
          default = [ ];
          description = ''
            Syncthing ignore patterns (https://docs.syncthing.net/users/ignoring.html) applied to every folder.
            Definitions concatenate (private config appends; mkForce replaces). Written to this device's .stignore
            and exported to each folder's synced .stglobalignore for devices not managed by Nix (`#include .stglobalignore`)
          '';
        };
      };
    };
}
