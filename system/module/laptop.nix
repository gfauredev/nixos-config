{
  lib,
  pkgs,
  ...
}: # Common configuration for laptops
let
  lidCloseLock = pkgs.writeShellApplication {
    name = "lid-close-lock-system";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.systemd
    ];
    text = ''
      drm_dir="''${DRM_CLASS_DIR:-/sys/class/drm}"
      for status_file in "$drm_dir"/card*-*/status; do
        [ -r "$status_file" ] || continue
        conn=$(basename "$(dirname "$status_file")")
        conn="''${conn#card*-}"
        case "$conn" in
        eDP-* | LVDS-* | DSI-* | Writeback-* | Virtual-*) continue ;;
        esac
        if [ "$(cat "$status_file" 2>/dev/null || true)" = "connected" ]; then
          exit 0
        fi
      done
      exec loginctl lock-sessions
    '';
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
  ];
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
