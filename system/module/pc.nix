{
  config,
  lib,
  pkgs,
  pkgs-unstable,
  ...
}: # Personal Computer
{
  imports = [
    ./machine.nix # Config for actual machines, not VMs, ISOs…
    ./secureboot.nix # Secure Boot (Lanzaboote)
    ./remap.nix # Remaps for PC usability
    ./print-scan.nix # Printing & scanning service
    ./i18n.nix # Internationalization
  ];

  # Start window managers at login on first TTYs (dash login shell reads /etc/profile)
  environment.loginShellInit = builtins.readFile ./login-manager.sh;

  hardware = {
    uinput.enable = true;
    graphics.enable = true;
    bluetooth.enable = lib.mkDefault true;
    bluetooth.powerOnBoot = lib.mkDefault false; # Save battery; enable on demand
    flipperzero.enable = true;
  };
  # Run non native binaries seamlessly
  boot.binfmt.emulatedSystems = [
    "aarch64-linux"
    # "wasm32-wasi"
    # "wasm64-wasi"
    # "x86_64-windows"
  ];
  boot.kernel.sysctl = {
    "vm.dirty_background_bytes" = 67108864; # 64 MB (avoids long USB unmount stalls)
    "vm.dirty_bytes" = 134217728; # 128 MB
  };

  security = {
    polkit.enable = lib.mkDefault true; # Allow GUI apps to get privileges
    rtkit.enable = lib.mkDefault true; # Tools for realtime (preemption)
  };
  security.pam = {
    services = {
      login.fprintAuth = false; # fprint auth for unlock, sudo … NOT for login (allow keystore unlock)
      hyprlock = { }; # Hyprland screen locker
    };
    loginLimits = [
      # {
      #   domain = "@audio";
      #   item = "memlock";
      #   type = "-";
      #   value = "unlimited";
      # }
      {
        domain = "@audio";
        item = "rtprio";
        type = "-";
        value = "90";
      }
      {
        domain = "@audio";
        item = "nofile";
        type = "soft";
        value = "99999";
      }
      {
        domain = "@audio";
        item = "nofile";
        type = "hard";
        value = "99999";
      }
    ];
  };
  users.groups = {
    plugdev = { };
    mtp = { };
    uinput = { };
    wg = { };
  };

  networking.firewall.enable = lib.mkDefault true;
  networking.useDHCP = lib.mkDefault true;
  services = {
    flatpak.enable = true;
    actual = {
      enable = true; # Finances software (needs HTTPS for Bank Sync)
      package = pkgs-unstable.actual-server;
      settings = {
        hostname = "127.0.0.1";
        port = 3000;
      };
    };
    caddy = {
      enable = true; # Local HTTPS reverse proxy (Bank Sync)
      globalConfig = ''
        admin off
        default_bind 127.0.0.1 ::1
      '';
      virtualHosts."actual.localhost".extraConfig = ''
        bind 127.0.0.1 ::1
        tls internal
        reverse_proxy 127.0.0.1:${toString config.services.actual.settings.port}
      '';
    };
    fstrim.enable = lib.mkDefault true; # Trim SSDs (better lifespan)
    fwupd.enable = lib.mkDefault true; # Update firmwares
    udisks2.enable = true; # Mount USB without privileges
    libinput.enable = true; # Enable touchpad support
    gnome.gnome-keyring.enable = true; # Manage secrets for apps
    pipewire = {
      enable = true; # Enable modern audio system PipeWire
      wireplumber.enable = true;
      alsa.enable = true; # Support kernel audio
      alsa.support32Bit = true; # Support kernel audio
      jack.enable = lib.mkForce true; # Support advanced audio FIX
      pulse.enable = true; # Support previous audio system
    };
    geoclue2 = {
      enable = true; # Location provider
      submitData = false; # Useless, laptop don’t have GPS
      submissionUrl = "https://beacondb.net/v2/geosubmit";
      geoProviderUrl = "https://beacondb.net/v1/geolocate";
      # geoProviderUrl="https://www.googleapis.com/geolocation/v1/geolocate?key=MY_KEY";
    };
    hardware.bolt.enable = lib.mkDefault false; # Thunderbolt devices manager
    gvfs.enable = lib.mkDefault true; # Samba client
    ananicy = {
      enable = true;
      package = pkgs.ananicy-cpp;
      rulesProvider = pkgs.ananicy-rules-cachyos; # Highly optimized CachyOS rule set
    };
    languagetool.enable = false; # Run on demand to avoid always-on JVM RAM usage
    udev = {
      packages = [
        pkgs.openocd
        # pkgs.android-udev-rules # Talk to Android devices
      ];
      extraRules = ''
        KERNEL=="uinput", MODE="0660", GROUP="uinput", OPTIONS+="static_node=uinput"

        KERNEL=="rtc0", GROUP="audio"
        KERNEL=="hpet", GROUP="audio"
        DEVPATH=="/devices/virtual/misc/cpu_dma_latency", OWNER="root", GROUP="audio", MODE="0660"

        SUBSYSTEM=="usb", ATTRS{manufacturer}=="NVIDIA Corp.", ATTRS{product}=="APX", GROUP="plugdev"
        SUBSYSTEM=="usb", ATTRS{idVendor}=="057e", ATTRS{idProduct}=="3000", MODE="0660", GROUP="plugdev"
        SUBSYSTEM=="usb", ATTRS{idVendor}=="0955", ATTRS{idProduct}=="7321", MODE="0660", GROUP="plugdev"

        SUBSYSTEM=="usb", ATTR{idVendor}=="09fb", ATTR{idProduct}=="6001", MODE="0660", GROUP="plugdev"
        SUBSYSTEM=="usb", ATTR{idVendor}=="09fb", ATTR{idProduct}=="6002", MODE="0660", GROUP="plugdev"
        SUBSYSTEM=="usb", ATTR{idVendor}=="09fb", ATTR{idProduct}=="6003", MODE="0660", GROUP="plugdev"
        SUBSYSTEM=="usb", ATTR{idVendor}=="09fb", ATTR{idProduct}=="6010", MODE="0660", GROUP="plugdev"
        SUBSYSTEM=="usb", ATTR{idVendor}=="09fb", ATTR{idProduct}=="6810", MODE="0660", GROUP="plugdev"
      '';
    };
  };
  # Allow system Flatpaks to execute despite noexec on /
  fileSystems."/var/lib/flatpak" = {
    depends = [ "/" ];
    device = "/var/lib/flatpak";
    fsType = "none";
    options = [
      "bind"
      "exec"
      "nodev"
      "nosuid"
      "noatime"
      "nofail"
    ];
  };

  # Remind to trust Caddy's local root CA in private config (NixOS sandbox prevents Caddy from auto-installing it)
  system.activationScripts.caddy-ca-hint.text = ''
    caddy_ca="/var/lib/caddy/.local/share/caddy/pki/authorities/local/root.crt"
    if [ -f "$caddy_ca" ] && ! grep -q "Caddy Local Authority" /etc/ssl/certs/ca-bundle.crt 2>/dev/null; then
      printf '\nINFO: Caddy internal CA is not yet trusted system-wide (needed for https://actual.localhost).\n' >&2
      printf '  Add its root.crt to security.pki.certificates in system config flake:\n' >&2
      printf '  sudo cat %s\n\n' "$caddy_ca" >&2
    fi
  '';

  location.provider = "geoclue2";
  systemd = {
    tmpfiles.rules = [ "d /var/lib/flatpak 0755 root root -" ];
    oomd = {
      enable = true;
      enableRootSlice = true;
      enableUserSlices = true;
    };
    user.slices = {
      "app" = {
        description = "User Applications";
        sliceConfig = {
          CPUWeight = 100; # Standard priority
          IOWeight = 100; # Standard priority
          MemoryHigh = "88%"; # High enough to avoid premature PSI spikes while capping runaway apps
          ManagedOOMMemoryPressure = "auto"; # Reclaim/kill runaway apps before system freezes
          ManagedOOMMemoryPressureLimit = "80%";
        };
      };
      "session" = {
        description = "Desktop Session"; # Applied to Hyprland via UWSM
        sliceConfig = {
          CPUWeight = 500; # 5x the CPU and I/O priority of standard apps
          IOWeight = 500; # 5x the CPU and I/O priority of standard apps
          MemoryLow = "512M"; # Protect compositor/bar/PipeWire from memory starvation
        };
      };
    };
  };

  xdg.portal.enable = true;
  xdg.portal.extraPortals = [ pkgs.xdg-desktop-portal-gtk ];

  # dejavu_fonts, freefont_ttf, gyre-fonts, TrueType substitutes
  # liberation_ttf, unifont, noto-fonts-color-emoji
  fonts.enableDefaultPackages = true;
  programs = {
    hyprland = {
      enable = true; # Main Window Manager
      withUWSM = true; # Run in systemd session.slice / app.slice
    };
    xwayland.enable = true; # Consider xwayland-satellite instead
    dconf.enable = true; # Recommended by virtualization wiki
    wireshark.enable = true; # Network analysis
    ghidra.enable = true; # Reverse engineering tool
    openvpn3.enable = lib.mkDefault true;
    amnezia-vpn.enable = lib.mkDefault true; # DPI resistant WireGuard
    fuse.enable = true;
    appimage.enable = true; # Run AppImages (may be a better way)
    appimage.binfmt = true; # Run AppImages seamlessly
    nix-ld.enable = true; # Run binaries, see: https://nixos-and-flakes.thiscute.world/best-practices/run-downloaded-binaries-on-nixos
    nix-ld.libraries = with pkgs; [
      alsa-lib
    ];
    # niri.enable = true; # See https://github.com/YaLTeR/niri
    fuse.userAllowOther = true;
  };
  environment.systemPackages = with pkgs; [
    man-pages # Documentation
    man-pages-posix # Documentation
    gitmoji-cli # Use emojis in commit messages
    browsh # 6ixel CLI web browser
    amneziawg-tools # CLI for Amnezia VPN
    tshark # Wireshark CLI
    termshark # Wireshark TUI
    kismet # Wireless network sniffer
    thc-hydra # Pentesting tool
    lynis # System security auditing TEST me
    vulnix # NixOS vulnerability scanner TEST me
    hydra-cli # CLI for Hydra CI
    hydra-check # Quickly check derivation status in Hydra
    tio # Serial
    killall # Quickly kill corresponding names
    # nsjail # Process isolation tool
    treecat # Dir structure <-> ASCII representation
    nss # Security tools
  ];
}
