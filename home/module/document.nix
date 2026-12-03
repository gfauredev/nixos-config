{ config, pkgs, ... }:
let
  onlyoffice-sandboxed = config.lib.sandbox.mkGui (
    { sloth, ... }:
    {
      app.package = pkgs.onlyoffice-desktopeditors;
      flatpak.appId = "org.onlyoffice.desktopeditors";
      bubblewrap = {
        network = false; # Offline office suite: prevent document exfiltration from ~/author & ~/collect
        sockets.x11 = true; # Qt/XWayland fallback
        bind.rw = [
          (sloth.mkdir (sloth.concat' sloth.xdgConfigHome "/onlyoffice"))
          (sloth.mkdir (sloth.concat' sloth.xdgDataHome "/onlyoffice"))
          (sloth.mkdir (sloth.concat' sloth.xdgCacheHome "/onlyoffice"))
          (sloth.concat' sloth.homeDir "/author")
          (sloth.concat' sloth.homeDir "/collect")
        ];
      };
    }
  );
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
    # sioyek # Minimalist PDF reader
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

  programs.mpv.enable = true; # Audio and video player
}
