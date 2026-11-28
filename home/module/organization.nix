{
  pkgs,
  pkgs-unstable,
  lib,
  ...
}: # Email, Calendar, Task, Contact, Note, Organization
{
  # options.organization = {
  #   email = {
  #     entry = lib.mkOption {
  #       default = "TODO";
  #       description = "Email app";
  #     };
  #     cmd = lib.mkOption {
  #       default = TODO;
  #       description = "Email app";
  #     };
  #   };
  #   calendar = {
  #     entry = lib.mkOption {
  #       default = "TODO";
  #       description = "Calendar app";
  #     };
  #     cmd = lib.mkOption {
  #       default = TODO;
  #       description = "Calendar app";
  #     };
  #   };
  # };

  config = {
    home.packages = with pkgs-unstable; [
      xournalpp # Handwriting notetaking
      # rnote # Modern handwriten note taking app
      # protonmail-desktop # Electron app worse than web app, no extensions
    ];

    programs = {
      thunderbird = {
        enable = false;
        package = pkgs.thunderbird-bin;
        profiles.default.isDefault = true;
      };
      anki.enable = true; # Best memorization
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
        mkdir --mode=700 --parents --verbose ~/author ~/collect ~/shelve
        echo "Existence of ~/author ~/collect ~/shelve ensured"
        mkdir --mode=700 --parents --verbose ~/image/camera ~/image/screenshot
        echo "Existence of ~/image/camera ~/image/screenshot ensured"
        ${pkgs.bat}/bin/bat ${./orga.md}
      '';
    };

    services = {
      activitywatch.enable = false; # To configure
      etesync-dav.enable = false; # E2E PIM sync
    };
  };
}
