{ lib, ... }:
{
  imports = [ ./machine.nix ];

  isServer = lib.mkDefault true;

  networking = {
    networkmanager.enable = lib.mkOverride 900 false; # Prefer systemd-networkd with stable MAC on servers
    useNetworkd = lib.mkDefault true;
    useDHCP = lib.mkDefault true;
  };

  # Cross-build ARM images on servers too
  boot.binfmt.emulatedSystems = [ "aarch64-linux" ];

  services = {
    nfs.server.enable = lib.mkDefault false;
    openssh = {
      enable = lib.mkDefault false; # Do not enable the OpenSSH daemon by default
      settings = {
        PermitRootLogin = lib.mkDefault "no";
        LogLevel = "VERBOSE"; # For fail2ban
        PasswordAuthentication = lib.mkDefault false;
      };
    };
    fail2ban.enable = lib.mkDefault true;
  };
}
