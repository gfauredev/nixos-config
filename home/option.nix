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
            uid = mkOption {
              type = types.ints.unsigned;
              default = 1000; # First normal user NixOS allocates
              description = "Numeric user ID (pin it in the shared user definition so NixOS uses the same)";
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
            remote = {
              public = mkOption {
                type = types.nullOr types.str;
                default = "https://github.com/gfauredev/nixos-config.git";
                description = "Git remote URL cloned or fast-forwarded at location.public during home activation (null to disable)";
              };
              private = mkOption {
                type = types.nullOr types.str;
                default = null;
                example = "git@github.com:gfauredev/nixos-config-private.git";
                description = "Git remote URL cloned or fast-forwarded at location.private during home activation (null to disable)";
              };
            };
          };
        };
      };
      secrets = {
        sopsFile = mkOption {
          type = types.nullOr types.path;
          default = null;
          example = lib.literalExpression "./secret/secret.yaml";
          description = ''
            SOPS-encrypted secrets file (set by the private flake): enables sops-nix for this home, decrypting with
            the user's age key ~/.config/sops/age/keys.txt (a recipient of the file) into $XDG_RUNTIME_DIR (tmpfs)
          '';
        };
        radicle.enable = mkOption {
          type = types.bool;
          default = false;
          description = ''
            Provision the Radicle identity (~/.radicle/keys/radicle & radicle.pub) from the `radicle/key` (OpenSSH
            private key) & `radicle/pub` keys of secrets.sopsFile
          '';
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
        exclude = mkOption {
          type = types.attrsOf (
            types.submodule {
              options = {
                type = mkOption {
                  type = types.enum [
                    "dir"
                    "file"
                    "any"
                  ];
                  default = "dir";
                  description = "Whether the glob names directories (excluded with their content), files, or both";
                };
                disposable = mkOption {
                  type = types.bool;
                  default = false;
                  description = "Regenerable junk: Syncthing may delete it along with its parent directory ((?d) prefix)";
                };
                large = mkOption {
                  type = types.bool;
                  default = false;
                  description = "Excluded only by small Syncthing devices and space-constrained backups";
                };
                backup = mkOption {
                  type = types.bool;
                  default = true;
                  description = "Exclude from backups (back)";
                };
                syncthing = mkOption {
                  type = types.bool;
                  default = true;
                  description = "Ignore in Syncthing folders";
                };
              };
            }
          );
          default = { };
          description = ''
            Single source of truth for files and directories excluded from backups and Syncthing, keyed by a glob
            matched against names at any depth. Rendered to ~/.config/backup/exclude-{common,large}.glob (rsync, rclone), to rustic profiles, to this
            device's .stignore, and to each folder's synced .stglobalignore (and .stglobalignore-small, which adds
            large entries) for devices not managed by Nix: `#include .stglobalignore` or `#include .stglobalignore-small`
          '';
        };
      };
    };
}
