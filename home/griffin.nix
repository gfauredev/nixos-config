{ ... }: # Main laptop Griffin
{
  imports = [
    ./desktop.nix # Desktop home (includes headless base)
    ./module/wayland/griffin.nix # Windows, Colors, Futile stuff
    ./module/web # Browsers
    ./module/organization.nix # Email, Calendar, Task, Contact, Note
    ./module/document.nix # Document, Spreadsheet, Presentation, PDF
    ./module/audio.nix # Audio Production & Creation
    ./module/video.nix
    ./module/electronics.nix # Engineering, EDA, CAD & 3D printing
    ./module/ai.nix # Local LLM inference & coding agents
    ./module/sec.nix # OSINT & security tools
    ./module/vpn.nix # VPN GUI & CLI clients
  ];
}
