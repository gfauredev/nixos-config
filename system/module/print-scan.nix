{ lib, pkgs, ... }:
{
  services = {
    printing = {
      enable = true; # Enable CUPS to print documents
      startWhenNeeded = true; # Socket-activate CUPS instead of running continuously
      browsed.enable = lib.mkDefault false; # Avoid cups-browsed attack surface
      listenAddresses = [ "127.0.0.1:631" ];
      allowFrom = [ "localhost" ];
      cups-pdf.enable = true; # Printing to PDF
    };
    avahi = {
      enable = lib.mkDefault true; # Discover printers & scanners on network
      openFirewall = lib.mkDefault false; # Restrict mDNS (UDP/5353) to trusted networks
      nssmdns4 = lib.mkDefault true;
      publish.enable = lib.mkForce false; # Conflicts with nixos/modules/services/printing/ipp-usb.nix
    };
    ipp-usb.enable = lib.mkDefault true; # USB printers
  };

  hardware = {
    sane.enable = lib.mkDefault true;
    sane.extraBackends = with pkgs; [ sane-airscan ];
  };
}
