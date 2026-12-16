{
  config,
  lib,
  pkgs,
  ...
}:
let
  inherit (import ../../lib { inherit lib; }) readScript;

  # Bind of the file opened through withFileLauncher (env SANDBOX_OPEN_SRC/DST, resolved by the NixPak
  # launcher before bwrap starts): without one, a missing path, skipped by NixPak's --bind-try
  openedFile = sloth: [
    (sloth.envOr "SANDBOX_OPEN_SRC" "/var/empty/none")
    (sloth.envOr "SANDBOX_OPEN_DST" "/var/empty/none")
  ];

  # A NixPak sandbox seeing none of the host files but the one it is asked to open (script/sandbox-open.sh),
  # from the command line and from its desktop entries
  withFileLauncher =
    pak: app:
    let
      launcher = pkgs.writeShellApplication {
        name = app;
        runtimeInputs = with pkgs; [
          coreutils
          gnused
        ];
        runtimeEnv = {
          SANDBOX_PAK = lib.getExe' pak app;
          SANDBOX_APP = app;
        };
        text = readScript ./script/sandbox-open.sh;
      };
    in
    pkgs.symlinkJoin {
      name = "${app}-sandboxed";
      paths = [
        launcher # First: its bin/${app} wins
        pak
      ];
      postBuild = ''
        # NixPak may link share/ straight into the store: turn it into a writable symlink tree
        for dir in "$out/share" "$out/share/applications"; do
          if [ -L "$dir" ]; then
            target=$(readlink -f "$dir")
            rm "$dir"
            cp -rs --no-preserve=mode "$target/." "$dir"
          fi
        done
        for desktop in "$out"/share/applications/*.desktop; do
          [ -f "$(readlink -f "$desktop")" ] || continue # Not an entry (NixPak's /dev/null for a renamed one)
          cp --remove-destination "$(readlink -f "$desktop")" "$desktop"
          chmod u+w "$desktop"
          sed -i -e 's|^Exec=[^ ]*|Exec=${lib.getExe launcher}|' -e 's|^TryExec=.*|TryExec=${lib.getExe launcher}|' "$desktop"
        done
      '';
      meta.mainProgram = app;
    };

  onlyoffice-pak = config.lib.sandbox.mkGui (
    { sloth, ... }:
    {
      app.package = config.lib.sandbox.wrapFlags pkgs.onlyoffice-desktopeditors [
        "--system-title-bar" # Window manager frame, not its own: a gap around the window unless maximized
        # FileChooser portal, not its own GTK dialog: picking any host file exposes only this one, read-write,
        # through the document portal (its own dialog runs inside the sandbox, seeing only bound files)
        "--xdg-desktop-portal"
      ];
      flatpak.appId = "org.onlyoffice.desktopeditors";
      bubblewrap = {
        network = false; # Offline office suite: no direct network access
        # Individual files are opened/saved via XDG FileChooser/Documents portal rather than blanket ~/author or ~/collect mounts
        # Bundled Qt has no Wayland backend (nixpkgs forces QT_QPA_PLATFORM=xcb): runs on Xwayland
        sockets.x11 = true;
        env = {
          DISPLAY = sloth.envOr "DISPLAY" ":0";
          XAUTHORITY = sloth.envOr "XAUTHORITY" (sloth.concat' sloth.homeDir "/.Xauthority");
        };
        bind.rw = [
          (openedFile sloth) # Read-write: edited and saved in place
          (sloth.mkdir (sloth.concat' sloth.xdgConfigHome "/onlyoffice"))
          (sloth.mkdir (sloth.concat' sloth.xdgDataHome "/onlyoffice"))
          (sloth.mkdir (sloth.concat' sloth.xdgCacheHome "/onlyoffice"))
        ];
      };
    }
  );

  onlyoffice-sandboxed = withFileLauncher onlyoffice-pak "onlyoffice-desktopeditors";

  # Offline PDF viewer sandbox seeing none of the host files but the opened one, read-only
  sioyek-pak = config.lib.sandbox.mkGui (
    { sloth, ... }:
    {
      app.package = pkgs.sioyek;
      flatpak.appId = "com.github.ahrm.sioyek";
      bubblewrap = {
        network = false; # Links open in the browser through the OpenURI portal
        env.QT_QPA_PLATFORM = "wayland";
        bind.ro = [
          (sloth.mkdir (sloth.concat' sloth.xdgConfigHome "/sioyek")) # Home Manager config (immutable)
          (openedFile sloth)
        ];
        bind.rw = [
          (sloth.mkdir (sloth.concat' sloth.xdgDataHome "/sioyek")) # Bookmarks, highlights, history
          (sloth.mkdir (sloth.concat' sloth.xdgCacheHome "/sioyek"))
        ];
      };
    }
  );

  sioyek-sandboxed = withFileLauncher sioyek-pak "sioyek";
in
{
  imports = [
    ./typst # Typst config
    ./font.nix # Additional fonts
  ];

  home.packages = with pkgs; [
    # calibre # Ebook management
    # Document & Spreadsheet & Presentation
    # quarto # Scientific and technical publishing system
    # hovercraft # impress.js presentations
    onlyoffice-sandboxed # Sandboxed office suite
    # kiwix # Offline reader for web
    # libreoffice-fresh # Office suite
    # PDF Reading & Editing & Scan
    # mupdf # Minimalist PDF reader
    # poppler-utils # PDF metadata reading/editing
    qpdf # More modern CLI PDF manipulation
    # pdf-sign # Automated PDF signing
    # pdfmixtool # Simple GUI to edit PDFs structure
    naps2 # Scan PDFs with OCR
    # ocrmypdf # Add a layer of text on scanned PDFs
    # tesseract # OCR on PDF or images
    # gnome.simple-scan # Document scanner
    # pdfpc # PDF Presentator Console
    # Diagrams
    # mermaid-cli # Markdown-like diagrams
    # plantuml-c4 # UML diagrams from text with additions
    # plantuml-server # Server for PlantUML
  ];

  programs = {
    mpv.enable = true; # Audio and video player
    sioyek = {
      enable = true; # Keyboard-focused PDF viewer (default for application/pdf, see desktop.nix)
      package = sioyek-sandboxed;
      # bépo: ctsr moves like hjkl, displaced commands go where Helix puts them (see editor/helix/settings.nix)
      # User bindings replace the default ones on the same key, even default prefixes like c in c/
      bindings = {
        move_right = "c"; # h, pans left (sioyek binds <left> to move_right)
        move_visual_mark_down = "t"; # j
        move_visual_mark_up = "s"; # k
        move_left = "r"; # l, pans right
        screen_down = "T"; # Quicker, like Helix T
        screen_up = "S"; # Quicker, like Helix S
        goto_left_smart = "C"; # Like Helix C (line start)
        goto_right_smart = "R"; # Like Helix R (line end)
        goto_toc = "h"; # t replacement
        rotate_clockwise = "j"; # r replacement
        rotate_counterclockwise = "J"; # R replacement
        external_search = "k"; # s replacement
        chapter_search = "l"; # c/ replacement
        add_highlight = "a"; # h replacement (gh, gH, dh unchanged)
        overview_definition = "e"; # l replacement
      };
      config = {
        check_for_updates_on_startup = "0"; # Offline sandbox anyway
        should_launch_new_instance = "1"; # Each sandbox only sees its own file: never reuse another instance
        should_load_tutorial_when_no_other_file = "0";
        should_warn_about_user_key_override = "0"; # Deliberate bépo overrides of default keys
        startup_commands = [ "toggle_custom_color" ]; # Recolor pages with the theme below
      }
      // lib.optionalAttrs (config.lib ? stylix) (
        let
          inherit (config.lib.stylix) colors;
          rgb = base: "${colors."${base}-dec-r"} ${colors."${base}-dec-g"} ${colors."${base}-dec-b"}";
        in
        lib.mapAttrs (_: lib.mkDefault) {
          background_color = rgb "base00"; # Around pages
          dark_mode_background_color = rgb "base00";
          custom_background_color = rgb "base00"; # Pitch-black OLED pages
          custom_text_color = rgb "base05";
          status_bar_color = rgb "base01";
          status_bar_text_color = rgb "base05";
        }
      );
    };
  };
}
