{
  lib,
  pkgs,
  config,
  ...
}: # Common configuration for laptops
let
  inherit (import ../../lib { inherit lib; }) readScript;
  lidCloseLock = pkgs.writeShellApplication {
    name = "lid-close-lock-system";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.systemd
    ];
    text = readScript ./script/lid-close-lock-system.sh;
  };
in
{
  imports = [ ./pc.nix ];
  nix.settings = {
    max-jobs = lib.mkOverride 900 2; # Cap parallel builds on 16GB laptops
    cores = lib.mkOverride 900 6; # 2×6=12 threads max (leaves 4+ threads uncontested alongside SCHED_IDLE)
  };
  systemd.services.nix-daemon.serviceConfig.MemoryMax = lib.mkOverride 900 "65%"; # Keep RAM headroom for interactive apps on 16GB laptops
  # DMA attack hardening (Thunderbolt/USB4, ExpressCard…): x86 kernels default to lazy IOMMU invalidation, which
  # leaves a device access to just-unmapped buffers; strict mode costs a few % of heavy DMA throughput
  boot.kernelParams = [
    "iommu.strict=1" # Invalidate IOTLB synchronously on every unmap
    "efi=disable_early_pci_dma" # Clear PCI bus mastering in the EFI stub, before the IOMMU is up
  ]
  # Nixpkgs kernels leave the Intel IOMMU off (INTEL_IOMMU_DEFAULT_ON unset) unless the firmware requests it:
  # strict mode would have nothing to act on, and devices access to all memory
  ++ lib.optional config.hardware.cpu.intel.updateMicrocode "intel_iommu=on";
  hardware.sensor.iio.enable = true; # Gyroscope & light sensor
  services = {
    fprintd.enable = lib.mkDefault true; # Support fingerprint readers
    illum.enable = true; # Brightness control
    logind.settings.Login = {
      HandleLidSwitch = "suspend";
      HandleLidSwitchExternalPower = "suspend";
      HandleLidSwitchDocked = "ignore";
      LidSwitchIgnoreInhibited = true;
    };
    # Always lock all sessions on lid close when no external monitors are plugged,
    # even when sleep/idle/lid inhibitors (e.g. inhib, backup, cfg, media) block suspend
    acpid = {
      enable = true;
      handlers.lid-close-lock = {
        event = "button/lid.*close";
        action = lib.getExe lidCloseLock;
      };
    };
  };
}
