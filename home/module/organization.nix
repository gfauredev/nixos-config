{
  pkgs,
  pkgs-unstable,
  lib,
  config,
  ...
}: # Email, Calendar, Task, Contact, Note, Organization
{
  options.organization = {
    email = {
      entry = lib.mkOption {
        default = "proton-framagenda";
        description = "Email (progressive web) app";
      };
      cmd = lib.mkOption {
        default = config.xdg.desktopEntries.proton-framagenda.exec;
        description = "Email (progressive web) app";
      };
    };
    calendar = {
      entry = lib.mkOption {
        default = "proton-framagenda";
        description = "Calendar (progressive web) app";
      };
      cmd = lib.mkOption {
        default = config.xdg.desktopEntries.proton-framagenda.exec;
        description = "Calendar (progressive web) app";
      };
    };
  };

  config = {
    home.packages = with pkgs-unstable; [
      # anki # Best memorization tool
      # protonmail-desktop # Electron app worse than web app, no extensions
      xournalpp # Handwriting notetaking
      # rnote # Modern handwriten note taking app
      # affine # Knowledge base # No Android app
      # anytype # Knowledge base
      # siyuan # Knowledge management # No p2p sync
      # silverbullet # Knowledge management # No p2p sync
      # mindforger # Outliner note taking
      # emanote # Structured view text notes
      # memos # Atomic memo hub
      # (actual-client.overrideAttrs (old: {
      #   postInstall = (old.postInstall or "") + ''
      #     wrapProgram $out/bin/actual --prefix LD_LIBRARY_PATH : "${
      #       lib.makeLibraryPath [ pkgs-unstable.stdenv.cc.cc.lib ]
      #     }"
      #   '';
      # })) # Finance management BUG cannot import self-signed certificate
    ];

    programs = {
      thunderbird = {
        enable = true;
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

    xdg.desktopEntries.proton-framagenda =
      let
        launchWebApps = pkgs.writeShellScript "launch-proton-framagenda" ''
          exec ${pkgs.firefox}/bin/firefox --new-window "https://mail.proton.me" "https://framagenda.org"
        '';
      in
      {
        name = "Proton Mail & Framagenda";
        genericName = "Mail & Calendar";
        comment = "Open Proton Mail and Framagenda in a dedicated Firefox window";
        icon = "firefox";
        terminal = false;
        categories = [
          "Network"
          "Email"
          "Office"
          "Calendar"
        ];
        exec = "${launchWebApps}";
      };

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
