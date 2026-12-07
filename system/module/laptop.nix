{
  lib,
  ...
}: # Common configuration for laptops
{
  imports = [ ./pc.nix ];
  nix.settings.max-jobs = lib.mkOverride 900 2; # Cap parallel builds on 16GB laptops
  hardware.sensor.iio.enable = true; # Gyroscope & light sensor
  services = {
    fprintd.enable = lib.mkDefault true; # Support fingerprint readers
    illum.enable = true; # Brightness control
    logind.settings.Login.HandleLidSwitch = "suspend";
  };
}
