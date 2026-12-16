{
  pkgs,
  pkgs-unstable,
  lib,
  config,
  ...
}: # Email, Calendar, Task, Contact, Note, Organization
let
  # Syncthing patterns from sync.exclude: a bare name matches files and directories (with content) at any depth
  ignores =
    large:
    lib.concatLists (
      lib.mapAttrsToList (
        name: e:
        lib.optional (e.syncthing && e.large == large) "${lib.optionalString e.disposable "(?d)"}${name}"
      ) config.sync.exclude
    );
in
{
  options.organization =
    let
      inherit (lib) mkOption types;
    in
    {
      email = {
        entry = mkOption {
          type = types.nullOr types.str;
          default = null;
          description = "Default email client desktop entry (without .desktop)";
        };
        cmd = mkOption {
          type = types.nullOr types.str;
          default = null;
          description = "Default email client command";
        };
      };
      calendar = {
        entry = mkOption {
          type = types.nullOr types.str;
          default = null;
          description = "Default calendar client desktop entry (without .desktop)";
        };
        cmd = mkOption {
          type = types.nullOr types.str;
          default = null;
          description = "Default calendar client command";
        };
      };
    };

  config = {
    home.packages = with pkgs-unstable; [
      xournalpp # Handwriting notetaking
      # rnote # Modern handwriten note taking app
    ];

    programs = {
      thunderbird = {
        enable = false;
        profiles.default.isDefault = true;
      };
      anki.enable = false; # Best memorization
      todoman.enable = false;
      himalaya = {
        enable = true;
        settings = { }; # Required by HM module when no accounts are declared here
      };
      khal = {
        enable = false;
        settings.default = {
          default_calendar = "perso-important";
          timedelta = "7d";
        };
      };
      khard.enable = false;
      pimsync.enable = false;
    };
    accounts.calendar.basePath = ".calendar";

    home.activation = {
      # lib.hm.dag.entryAfter ensures it runs after necessary setup steps
      home-folders = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
        run mkdir --mode=700 --parents --verbose ~/author ~/collect ~/shelve ~/image/camera
        ${pkgs.bat}/bin/bat --paging=never ${./orga.md}
      '';
    };

    # accounts.email.accounts = { Configured privately }
    accounts.calendar.accounts =
      let
        ics = {
          type = "http";
        };
      in
      {
        changements-heure-fr = {
          remote = ics // {
            # TODO Check URL, might be outdated
            url = "https://static.data.gouv.fr/resources/calendrier-des-jours-de-changements-dheure-dates-de-passage-a-lheure-dete-heure-dhiver/20241022-131447/calendrier-dates-de-changement-dheure-france.ics";
          };
          khal.enable = true;
        };
        jours-feries-fr = {
          remote = ics // {
            # TODO Check URL, might be outdated
            url = "https://etalab.github.io/jours-feries-france-data/ics/jours_feries_metropole.ics";
          };
          khal.enable = true;
        };
        vacances-scolaires-fr = {
          remote = ics // {
            # TODO Check URL, might be outdated
            url = "https://fr.ftp.opendatasoft.com/openscol/fr-en-calendrier-scolaire/Zone-A-B-C-Corse.ics";
          };
          khal.enable = true;
        };
        # More configured privately
      };
    # accounts.contact.accounts = { Configured privately }

    services = {
      activitywatch = {
        enable = true;
        package = pkgs.aw-server-rust; # Lightweight Rust backend (instead of Python aw-server)
        settings = {
          address = "127.0.0.1";
          port = 5600;
        };
        watchers.awatcher = {
          package = pkgs.awatcher; # Native Wayland/Hyprland active-window + idle tracker
          executable = "awatcher";
        };
      };
      etesync-dav.enable = false; # E2E PIM sync
      syncthing.enable = true; # Local-LAN P2P syncing (started/stopped by system syncthing-gate on trusted networks)
      syncthing = {
        overrideDevices = lib.mkDefault true; # No imperative config
        overrideFolders = lib.mkDefault true; # No imperative config
        settings = {
          options = {
            relaysEnabled = false; # Strictly local-network sync (no public relays)
            globalAnnounceEnabled = false; # Strictly local-network discovery (no global servers)
            natEnabled = false; # No UPnP/NAT-PMP port mapping for local-only sync
            localAnnounceEnabled = true;
            urAccepted = -1; # Disable anonymous usage reporting
            crashReportingEnabled = false; # Disable automatic crash report uploads
            autoUpgradeIntervalH = 0; # NixOS manages upgrades declaratively
          };
          folders =
            let
              default = {
                type = "sendreceive";
                devices = config.sync.default-devices;
                ignorePatterns = ignores false; # Replaces each folder's .stignore on syncthing-init (sync.exclude)
                versioning = {
                  type = "simple";
                  params.keep = "4";
                  params.cleanoutDays = "180";
                };
              };
            in
            {
              author = default // {
                path = "${config.user.home}/author";
              };
              collect = default // {
                path = "${config.user.home}/collect";
              };
              camera = default // {
                # Store picture when taken, synced with phone’s DCIM/Camera
                path = "${config.home.sessionVariables.XDG_PICTURES_DIR}/camera";
              };
              screenshots = default // {
                # Store screenshot when taken, synced with phone’s Pictures/Screenshots
                path = "${config.home.sessionVariables.XDG_PICTURES_DIR}/screenshot";
              };
              shelve = default // {
                path = "${config.user.home}/shelve";
              };
            };
        };
      };
    };

    # awatcher reads ~/.config/awatcher/config.toml (not ~/.config/activitywatch/awatcher/awatcher.toml)
    xdg.configFile."awatcher/config.toml".source =
      (pkgs.formats.toml { }).generate "awatcher-config.toml"
        {
          server = {
            host = config.services.activitywatch.settings.address;
            inherit (config.services.activitywatch.settings) port;
          };
          awatcher = {
            idle-timeout-seconds = 180;
            poll-time-idle-seconds = 30;
            poll-time-window-seconds = 30;
          };
        };

    systemd.user.services = {
      # Start awatcher only once Hyprland/UWSM exports WAYLAND_DISPLAY and restart on transient failures
      activitywatch-watcher-awatcher = {
        Unit = {
          After = lib.mkForce [
            "activitywatch.service"
            "graphical-session.target"
          ];
          PartOf = [ "graphical-session.target" ];
          X-Restart-Triggers = [ "${config.xdg.configFile."awatcher/config.toml".source}" ];
        };
        Service = {
          Restart = "on-failure";
          RestartSec = 5;
        };
        Install.WantedBy = lib.mkForce [ "graphical-session.target" ];
      };
      # Managed by system-level syncthing-gate (runs only on trusted networks)
      syncthing.Install.WantedBy = lib.mkForce [ ];
      syncthing-init = {
        Unit.PartOf = [ "syncthing.service" ];
        Install.WantedBy = lib.mkForce [ "syncthing.service" ];
        # Export the same patterns to synced files in each existing folder, so devices not managed by Nix only need
        # `#include .stglobalignore` (or `#include .stglobalignore-small` on phones) in their own .stignore
        Service.ExecStartPost =
          let
            header = [
              "// Generated by nixos-config (sync.exclude): edits are overwritten"
            ];
            exports = {
              ".stglobalignore" = pkgs.writeText "stglobalignore" (
                lib.concatStringsSep "\n" (
                  header
                  ++ [ "// Use it from a device's own .stignore with: #include .stglobalignore" ]
                  ++ ignores false
                )
                + "\n"
              );
              ".stglobalignore-small" = pkgs.writeText "stglobalignore-small" (
                lib.concatStringsSep "\n" (
                  header
                  ++ [
                    "// Small devices (phones): #include .stglobalignore-small (also skips large files)"
                    "#include .stglobalignore"
                  ]
                  ++ ignores true
                )
                + "\n"
              );
            };
            folderPaths = lib.mapAttrsToList (_: f: f.path) config.services.syncthing.settings.folders;
          in
          [
            "${pkgs.writeShellScript "syncthing-export-ignores" ''
              for dir in ${lib.escapeShellArgs folderPaths}; do
                [ -d "$dir" ] || continue
                ${lib.concatStrings (
                  lib.mapAttrsToList (name: file: ''
                    if ! ${pkgs.diffutils}/bin/cmp -s ${file} "$dir/${name}"; then
                      ${pkgs.coreutils}/bin/install -m 0644 ${file} "$dir/${name}" ||
                        printf 'syncthing-export-ignores: cannot write %s\n' "$dir/${name}" >&2
                    fi
                  '') exports
                )}
              done
            ''}"
          ];
      };
    };
  };
}
