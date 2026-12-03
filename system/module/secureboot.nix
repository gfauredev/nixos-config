{ lib, ... }:
{
  boot = {
    loader.systemd-boot.enable = lib.mkForce false; # Disabled for secure boot
    lanzaboote = {
      enable = true;
      pkiBundle = "/var/lib/sbctl";
      configurationLimit = lib.mkDefault 6; # Prevent old UKIs from filling the /boot ESP
    };
    # bootspec.enable = true; # Additional info for Secure Boot support
  };
}
