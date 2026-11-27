{ lib, pkgs, ... }:
{
  services = {
    printing = {
      enable = true; # Enable CUPS to print documents
      cups-pdf.enable = true; # Printing to PDF
    };
    avahi = {
      enable = lib.mkDefault true; # Discover printers & scanners on network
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
