{ lib, ... }:
{
  boot = {
    loader.systemd-boot.enable = lib.mkForce false; # Disabled for secure boot
    lanzaboote = {
      enable = true;
      pkiBundle = "/var/lib/sbctl";
      configurationLimit = lib.mkDefault 6; # Prevent old UKIs from filling the /boot ESP
      settings.editor = lib.mkDefault false; # Prevent boot-time cmdline edits if Secure Boot is unenrolled/Setup Mode
    };
    # bootspec.enable = true; # Additional info for Secure Boot support
  };
}
