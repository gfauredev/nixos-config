{
  lib,
  ...
}: # Common configuration for laptops
{
  imports = [ ./pc.nix ];
  hardware.sensor.iio.enable = true; # Gyroscope & light sensor
  services = {
    fprintd.enable = lib.mkDefault true; # Support fingerprint readers
    illum.enable = true; # Brightness control
  };
}
