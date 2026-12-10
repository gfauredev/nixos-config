{
  lib,
  ...
}: # Common configuration for laptops
{
  imports = [ ./pc.nix ];
  nix.settings = {
    max-jobs = lib.mkOverride 900 2; # Cap parallel builds on 16GB laptops
    cores = lib.mkOverride 900 6; # 2×6=12 threads max (leaves 4+ threads uncontested alongside SCHED_IDLE)
  };
  systemd.services.nix-daemon.serviceConfig.MemoryHigh = lib.mkOverride 900 "60%"; # Keep RAM headroom for interactive apps on 16GB laptops
  hardware.sensor.iio.enable = true; # Gyroscope & light sensor
  services = {
    fprintd.enable = lib.mkDefault true; # Support fingerprint readers
    illum.enable = true; # Brightness control
    logind.settings.Login.HandleLidSwitch = "suspend";
  };
}
