{
  lib,
  pkgs,
  config,
  ...
}:
let
  inherit (import ../../../lib { inherit lib; }) readScript;
  # rsync, rclone and rustic globs from sync.exclude: `name/**` excludes a directory's content for all three
  # (rclone only matches directories through `/**`), `**/name/**` its nested occurrences
  backupGlobs =
    large:
    lib.concatLists (
      lib.mapAttrsToList (
        name: e:
        lib.optionals (e.backup && e.large == large) (
          lib.optional (e.type != "dir") name
          ++ lib.optionals (e.type != "file") [
            "${name}/**"
            "**/${name}/**"
          ]
        )
      ) config.sync.exclude
    );
  globFile = globs: pkgs.writeText "exclude.glob" (lib.concatLines globs); # rsync & rclone
  rusticProfile =
    globs:
    (pkgs.formats.toml { }).generate "rustic.toml" {
      backup = {
        globs = map (glob: "!${glob}") globs; # rustic only excludes negated ones
        exclude-if-present = [ "CACHEDIR.TAG" ];
      };
    };
in
{
  imports = [
    ./alias.nix
    ./nushell
  ];
  home.packages =
    with pkgs;
    let
      backup = writeShellApplication {
        name = "back";
        runtimeInputs = [
          coreutils
          findutils
          jq
          rclone
          rsync
          rustic
          systemd
          trash-cli
        ];
        text = readScript ./script/backup.sh;
      };
      # Consider making this script a package available in this flake’s nix shell (dev environment)
      configure = writeShellApplication {
        name = "cfg";
        runtimeInputs = [
          coreutils
          curl # GitHub API without gh (cfg ci)
          gh # Authenticated GitHub API (cfg ci)
          git
          gitleaks
          gnused
          home-manager
          jq
          nh
          nix
          nixos-rebuild
          openssh
          release
          systemd
        ];
        text = ''
          ROOT_DIR=${lib.escapeShellArg config.location.root}
          PRIVATE_DIR=${lib.escapeShellArg config.location.private}
          PUBLIC_DIR=${lib.escapeShellArg config.location.public}
          SUBFLAKE_INPUT="public"
          ${readScript ./script/configure.sh}
        '';
      };
      develop = writeShellApplication {
        name = "dev";
        runtimeInputs = [
          direnv
          nix
        ];
        text = ''
          if [ "$#" -ne 1 ] || [ -z "$1" ]; then
            printf 'Usage: dev <template>\n' >&2
            exit 2
          fi
          nix flake init --template ${lib.escapeShellArg config.dev-templates}#"$1" &&
            direnv allow
        '';
      };
      inherit (import ../../../lib/script.nix { inherit lib pkgs; })
        dateEdit
        extract
        release
        usbMount
        timezone
        ;
      inhibit = writeShellApplication {
        name = "inhib";
        runtimeInputs = [
          coreutils
          gnused
          libnotify
          procps
          systemd
        ];
        text = readScript ../launcher/vicinae/script/inhib.sh;
      };
      smart-commit = writeShellApplication {
        name = "cmt";
        runtimeInputs = [
          git
          gitmoji-cli
        ];
        text = readScript ./script/smart-commit.sh;
      };
      smart-terminal = writeShellApplication {
        name = "t";
        runtimeEnv = lib.optionalAttrs (config ? term) {
          TERM_NEW_WINDOW = config.term.newWindow;
          TERM_EXEC = config.term.exec;
          TERM_CWD = config.term.cwd;
        };
        text = readScript ./script/smart-terminal.sh;
      };
      typst-compile = writeShellApplication {
        name = "typ";
        runtimeInputs = [
          coreutils
          findutils
          typst
        ];
        text = readScript ./script/typ.sh;
      };
    in
    [
      backup # Backup with rustic, rclone or rsync
      develop # Quickly copy and start dev template
      configure # Configure this flake config
      dateEdit # Open text files, prepend current date to the first one
      extract # Extract any compressed file
      inhibit # Quickly inhibit sleep, idle, shutdown
      release # Tag HEAD with the next SemVer version from Conventional Commits
      smart-commit # Quickly commit or amend, lint message
      smart-terminal # Open a terminal quickly with first parameter always cd
      typst-compile # Compile the latest edited Typst file in current dir
      usbMount # Quickly mount or unmount a USB device in ~/usb
      ripgrep-all # ripgrep for non-text files
      trash-cli # Manage a trash from CLI, used in scripts and aliases (d, empty, restore)
      timezone # Set timezone according to IP geolocation
    ];

  home = {
    sessionVariables.PAGER = "${pkgs.ov}/bin/ov";
    shell = {
      enableShellIntegration = false; # Only for the following
      enableNushellIntegration = true;
    };
  };

  programs = {
    zoxide.enable = true; # Smart cd
    broot.enable = true; # Quick fuzzy file finder
    atuin.enable = true; # Cross shell, smart command history
    bat.enable = true; # Better cat with syntax highlighting
    fd.enable = true; # Better find
    ripgrep.enable = true; # Better grep
    carapace.enable = true; # Cross shell completions
    eza.enable = false; # Better ls
    gh.enable = true; # GitHub official CLI
    nh = {
      enable = true; # Yet another Nix CLI helper
      flake = config.location.private;
    };
    fish = {
      enable = true; # Friendly shell, to provide completions to Nushell
      # Expose Home Manager generated and NixOS/profile vendor completions even in non-interactive `fish -c`
      shellInit = ''
        for __fish_comp_dir in \
          "$HOME/.local/share/fish/home-manager/generated_completions" \
          "$HOME/.nix-profile/share/fish/vendor_completions.d" \
          "/etc/profiles/per-user/$USER/share/fish/vendor_completions.d" \
          "/run/current-system/sw/share/fish/vendor_completions.d"
          if test -d "$__fish_comp_dir"; and not contains -- "$__fish_comp_dir" $fish_complete_path
            set -a fish_complete_path "$__fish_comp_dir"
          end
        end
        set -e __fish_comp_dir
      '';
    };
    gh-dash.enable = true; # GitHub dashboard
    jq.enable = true; # JSON parsing and request tool
    translate-shell.enable = true; # Google Translate CLI
    fastfetch.enable = true; # Quick system info
    less.enable = false; # Bugged, don’t respects lesskeys
    lesspipe.enable = false;
    broot.settings = {
      default_flags = "g"; # Git
      special_paths = lib.mkForce { }; # Remove them
      verbs = [
        {
          invocation = "edit";
          key = "enter";
          shortcut = "e";
          external = "$EDITOR {file}:{line}";
          apply_to = "text_file";
          leave_broot = false;
          set_working_dir = true;
        }
      ];
    };
    atuin.settings = {
      enter_accept = true; # Don’t currently work on Nushell
      workspaces = true; # Filter commands executed in Git repo
      ctrl_n_shortcuts = true; # Ctrl+[1-9] quickly select cmd
      update_check = false; # Nix pins the version: don't call api.atuin.sh on startup
    };
  };

  xdg.configFile = {
    # One linked directory (as before), so generated files never collide with a previous generation
    "backup".source = pkgs.linkFarm "backup-excludes" {
      "exclude-common.glob" = globFile (backupGlobs false); # sync.exclude (shared with Syncthing)
      "exclude-large.glob" = globFile (backupGlobs true); # sync.exclude large = true
      "exclude-img.glob" = ./script/backup/exclude-img.glob;
    };
    # Profiles of `back`, usable by hand (rustic -P backup…). All globs in each: an inherited list would be replaced
    "rustic/backup.toml".source = rusticProfile (backupGlobs false);
    "rustic/backup-small.toml".source = rusticProfile (backupGlobs false ++ backupGlobs true);
    "rustic/backup-cloud.toml".source = (pkgs.formats.toml { }).generate "rustic.toml" {
      # Cloud copies are thinned, local repositories keep everything until space runs out
      forget = {
        keep-daily = 7;
        keep-weekly = 8;
        keep-monthly = 24;
        keep-yearly = 10;
      };
    };
    # Carapace's own gpg completer offers files after --edit-key and similar options; fish's lists keys
    "carapace/choices/gpg".text = "gpg/fish@bridge";
    "carapace/specs/nft.yaml".source = ./carapace/nft.yaml;
    "commitlintrc.yaml".source = ./commitlintrc.yaml;
    "ov/config.yaml".source = ./ov.yaml;
    "tio/config".source = ./tio.ini;
  };
}
