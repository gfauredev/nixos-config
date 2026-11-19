{ pkgs, lib, ... }: # Configuration for actual machines, not VMs or live ISOs
{
  imports = [ ./filesystem.nix ];

  nix = {
    daemonCPUSchedPolicy = "idle";
    daemonIOSchedClass = "idle";
    optimise.automatic = lib.mkDefault true; # Scheduled hard-link dedup (avoids per-write fsync)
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
    consoleLogLevel = 0; # Don’t clutter screen at boot
  };

  # security.apparmor.enable = lib.mkDefault true; # To configure when available

  services = {
    power-profiles-daemon.enable = lib.mkDefault true; # Native HWP/EC power profiles (no polling)
    thermald.enable = lib.mkDefault true; # Keep CPU cool
    localtimed.enable = lib.mkDefault true;
    chrony.enable = lib.mkDefault true; # Handles laptop suspend/resume & roaming networks
    dnscrypt-proxy.enable = true; # See https://wiki.nixos.org/wiki/Encrypted_DNS TEST it
    usbguard.enable = true;
    smartd.enable = true; # SMART Hard drive monitoring
    logind.settings.Login = {
      HandlePowerKey = "hibernate";
      HandlePowerKeyLongPress = "reboot";
      HandleLidSwitch = "suspend";
    };
    dnscrypt-proxy.settings = {
      sources.public-resolvers = {
        urls = [
          "https://download.dnscrypt.info/resolvers-list/v3/public-resolvers.md"
          "https://raw.githubusercontent.com/DNSCrypt/dnscrypt-resolvers/master/v3/public-resolvers.md"
        ];
        cache_file = "public-resolvers.md";
        # See https://github.com/DNSCrypt/dnscrypt-resolvers/blob/master/v3/public-resolvers.md
        minisign_key = "RWQf6LRCGA9i53mlYecO4IzT51TGPpvWucNSCh1CBM0QTaLn73Y7GFO3"; # gitleaks:allow
      };
      bootstrap_resolvers = [
        "9.9.9.9:53"
        "86.54.11.1:53"
      ]; # Avoid looping through Blocky when fetching resolver lists
      ipv4_servers = true;
      ipv6_servers = true;
      dnscrypt_servers = true;
      doh_servers = true;
      odoh_servers = true;
      require_dnssec = true;
      require_nolog = true;
      require_nofilter = false; # Allow filtered resolvers (aligned with Blocky fallbacks)
    };
    usbguard.IPCAllowedGroups = [ "wheel" ];
    smartd = {
      autodetect = true;
      notifications.systembus-notify.enable = true;
    };
  };

  environment.systemPackages = with pkgs; [
    bubblewrap # Unprivileged sandboxing
  ];
}
