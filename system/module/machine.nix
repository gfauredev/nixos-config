{
  config,
  pkgs,
  lib,
  ...
}: # Configuration for actual machines, not VMs or live ISOs
{
  imports = [
    ./filesystem.nix
    ./home-activation.nix # Homes pre-installed by the live ISO installer, activated at first boot
    ./impermanence.nix
  ];

  nix = {
    daemonCPUSchedPolicy = "idle";
    daemonIOSchedClass = "idle";
    optimise = {
      automatic = lib.mkDefault true; # Scheduled hard-link dedup (avoids per-write fsync)
      dates = lib.mkDefault [ "Sun *-*-* 14:00:00" ]; # Run after Saturday GC pass
    };
    gc.automatic = lib.mkDefault false; # Managed by programs.nh.clean below
  };

  programs.nh = {
    enable = lib.mkDefault true;
    clean = {
      enable = lib.mkDefault true;
      dates = lib.mkDefault "Sat *-*-* 18:00:00"; # Run after Saturday noon HM autoExpire
      extraArgs = lib.mkDefault "--keep-since 7d --keep 5 --no-direnv";
    };
  };

  # Also started in the background by `cfg` after each rebuild: root GC talks to the store directly
  # (not via the idle-scheduled nix-daemon), so keep it from competing with interactive work
  systemd.services.nh-clean.serviceConfig = lib.mkIf config.programs.nh.clean.enable {
    Nice = 19;
    CPUSchedulingPolicy = "idle";
    IOSchedulingClass = "idle";
  };
  # Let local active admins start (only start) this retention-bound GC without a password prompt
  security.polkit.extraConfig = lib.mkIf config.programs.nh.clean.enable ''
    polkit.addRule(function (action, subject) {
      if (action.id == "org.freedesktop.systemd1.manage-units" &&
          action.lookup("unit") == "nh-clean.service" &&
          action.lookup("verb") == "start" &&
          subject.local && subject.active && subject.isInGroup("wheel")) {
        return polkit.Result.YES;
      }
    });
  '';

  # linux-firmware (Wi-Fi, Bluetooth, GPU DMC/GuC/HuC…): was implied by the removed installer/scan/not-detected.nix import
  hardware.enableRedistributableFirmware = lib.mkDefault true;

  documentation = {
    nixos.enable = true;
    dev.enable = lib.mkDefault false; # Nix devdoc/API docs aren't cached: rebuilt locally on each Nix update
    nixos.includeAllModules = false;
  };

  boot = {
    loader.systemd-boot = {
      enable = lib.mkDefault true; # Lightweight boot manager
      editor = lib.mkDefault false; # Prevent boot-time kernel cmdline injection (e.g. init=/bin/sh)
      configurationLimit = lib.mkDefault 6; # Limit prev confs
    };
    # loader.efi.canTouchEfiVariables = lib.mkDefault true; # Ok for proper UEFI
    kernel.sysctl = {
      "vm.swappiness" = 80; # Favor compressed zswap RAM cache over disk thrashing
      "vm.page-cluster" = 0; # Disable 8-page swap readahead for low-latency zswap/NVMe
    };
    kernelParams = [
      "zswap.enabled=1" # Compressed RAM cache for swap pages (uses built-in zstd compressor)
      "zswap.max_pool_percent=20" # Zswap allowed RAM%
      "zswap.shrinker_enabled=1" # Shrink pool proactively on high memory demand
    ];
    consoleLogLevel = 3; # Quiet boot while still surfacing kernel errors
  };

  networking = {
    firewall.enable = lib.mkDefault true;
    # Network Time Security (RFC 8915) capable servers: diverse operators & jurisdictions so chrony
    # can outvote one faulty/compromised source (NTS-KE over TCP/4460, then authenticated NTP UDP/123)
    timeServers = [
      "time.cloudflare.com" # Cloudflare, global anycast: https://www.cloudflare.com/time/
      "nts.netnod.se" # Netnod, Swedish national time (Sweden): https://www.netnod.se/nts/network-time-security
      "ptbtime1.ptb.de" # PTB, German national metrology institute (Braunschweig): https://www.ptb.de/cms/en/ptb/fachabteilungen/abtq/fb-q4/ag-q42/time-synchronization-of-computers-using-the-network-time-protocol-ntp.html
      "ptbtime4.ptb.de" # PTB (Berlin site), same operator as above
    ];
  };

  services = {
    power-profiles-daemon.enable = lib.mkDefault true; # Native HWP/EC power profiles (no polling)
    thermald.enable = lib.mkDefault config.hardware.cpu.intel.updateMicrocode; # Intel DPTF/RAPL thermal management
    chrony = {
      enable = lib.mkDefault true; # Handles suspend/resume & roaming networks
      # Authenticated time: unauthenticated NTP lets any on-path network shift the clock,
      # breaking DoH/DoT certificate validation (forcing Blocky's plaintext fallback) and TOTP
      enableNTS = true;
      extraConfig = ''
        # TimeNL by SIDN Labs, Dutch .nl registry (Netherlands): https://nts.time.nl/
        # (declared here: the NixOS module turns any server name containing "pool" into a `pool` directive)
        server ntppool1.time.nl iburst nts
        server ntppool2.time.nl iburst nts
        # Skip certificate validity dates for the first clock update only, so NTS still bootstraps
        # when the RTC is lost/far off (expired or not-yet-valid certificates would otherwise block sync)
        nocerttimecheck 1
      '';
    };
    usbguard.enable = lib.mkDefault false; # Enabled along private allow rules WARN recommended
    smartd = {
      enable = true; # SMART Hard drive monitoring
      autodetect = true;
    };
  };

  environment.systemPackages = with pkgs; [
    bubblewrap # Unprivileged sandboxing
    smartmontools # Monitor health of drives (accessible to root/sudo)
    wireshark-cli # Wireshark CLI
    kismet # Wireless network sniffer
    tree # Deep directory listing
  ];
}
