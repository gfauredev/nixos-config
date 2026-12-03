{ ... }: # Secondary laptop: HP tent-like
{
  imports = [
    ./desktop.nix # Desktop home (includes headless base)
    ./module/wayland/chimera.nix # Windows, Colors, Futile stuff
    ./module/web # Browsers
    ./module/document.nix # Document, Spreadsheet, Presentation, PDF
  ];
}
