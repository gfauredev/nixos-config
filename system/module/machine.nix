{ pkgs, lib, ... }: # Configuration for actual machines, not VMs or live ISOs
{
  imports = [ ./filesystem.nix ];

  nix = {
    daemonCPUSchedPolicy = "idle";
    daemonIOSchedClass = "idle";
    optimise = {
      automatic = lib.mkDefault true; # Scheduled hard-link dedup (avoids per-write fsync)
      dates = lib.mkDefault [ "weekly" ];
    };
    gc = {
      automatic = lib.mkDefault true;
      dates = lib.mkDefault "weekly";
      options = lib.mkDefault "--delete-older-than 7d";
    };
  };

  documentation = {
    nixos.enable = true;
    dev.enable = true;
    nixos.includeAllModules = false;
  };

  boot = {
    loader.systemd-boot.enable = lib.mkDefault true; # Lightweight boot manager
    # loader.efi.canTouchEfiVariables = lib.mkDefault true; # Ok for proper UEFI
    kernelParams = [
      "zswap.enabled=1" # Compressed RAM cache for swap pages
      "zswap.compressor=lz4" # Low-latency compression for interactive swap-in/out
      "zswap.max_pool_percent=20" # Zswap allowed RAM%
      "zswap.shrinker_enabled=1" # Shrink pool proactively on high memory demand
    ];
    loader.systemd-boot.configurationLimit = lib.mkDefault 6; # Limit prev confs
    consoleLogLevel = 3; # Quiet boot while still surfacing kernel errors
  };

  # security.apparmor.enable = lib.mkDefault true; # To configure when available

  services = {
    power-profiles-daemon.enable = lib.mkDefault true; # Native HWP/EC power profiles (no polling)
    thermald.enable = lib.mkDefault true; # Keep CPU cool
    localtimed.enable = lib.mkDefault true;
    chrony.enable = lib.mkDefault true; # Handles laptop suspend/resume & roaming networks
    usbguard.enable = true; # Rules configured in private flake; root-only IPC (use sudo usbunguard)
    smartd.enable = true; # SMART Hard drive monitoring
    logind.settings.Login = {
      HandlePowerKey = "suspend";
      HandlePowerKeyLongPress = "reboot";
      HandleLidSwitch = "suspend";
    };
    smartd = {
      autodetect = true;
      notifications.systembus-notify.enable = true;
    };
  };

  environment.systemPackages = with pkgs; [
    bubblewrap # Unprivileged sandboxing
    wireshark-cli # Wireshark CLI
    kismet # Wireless network sniffer
  ];
}
