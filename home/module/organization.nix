{
  pkgs,
  pkgs-unstable,
  lib,
  ...
}: # Email, Calendar, Task, Contact, Note, Organization
{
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
      run mkdir --mode=700 --parents --verbose ~/author ~/collect ~/shelve
      run mkdir --mode=700 --parents --verbose ~/image/camera ~/image/screenshot
      ${pkgs.bat}/bin/bat --paging=never ${./orga.md}
    '';
  };

  # accounts.email.accounts = { Configured privately }
  accounts.calendar.accounts =
    let
      ics = {
        type = "caldav";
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
    activitywatch.enable = true; # TODO configure
    etesync-dav.enable = false; # E2E PIM sync
  };
}
