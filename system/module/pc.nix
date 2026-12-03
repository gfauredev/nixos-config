{
  lib,
  pkgs,
  ...
}: # Personal Computer
{
  imports = [
    ./machine.nix # Config for actual machines, not VMs, ISOs…
    ./remap.nix # Remaps for PC usability
    ./print-scan.nix # Printing & scanning service
    ./i18n.nix # Internationalization
  ];

  # Start window managers at login on first TTYs (dash login shell reads /etc/profile)
  environment.loginShellInit = builtins.readFile ./login-manager.sh;

  hardware = {
    graphics.enable = true;
    bluetooth.enable = lib.mkDefault true;
    bluetooth.powerOnBoot = lib.mkDefault false; # Save battery; enable on demand
  };
  # Run non native binaries seamlessly
  boot.binfmt.emulatedSystems = [
    "aarch64-linux" # "wasm32-wasi" # "wasm64-wasi" # "x86_64-windows"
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
    wg = { };
  };

  networking.firewall = {
    enable = lib.mkDefault true;
    # Direct LAN transfers for Syncthing (22000 sync, 21027 discovery) and LocalSend (53317)
    # TODO Consider restricting to trusted networks in private config
    allowedTCPPorts = [
      22000
      53317
    ];
    allowedUDPPorts = [
      21027
      22000
      53317
    ];
  };
  networking.useDHCP = lib.mkDefault true;
  services = {
    flatpak.enable = true;
    fstrim.enable = lib.mkDefault true; # Trim SSDs (better lifespan)
    fwupd.enable = lib.mkDefault true; # Update firmwares
    udisks2.enable = true; # Mount USB without privileges
    libinput.enable = true; # Enable touchpad support
    gnome.gnome-keyring.enable = true; # Manage secrets for apps
    pipewire = {
      enable = true; # Enable modern audio system PipeWire
      wireplumber = {
        enable = true;
        # Prevent WirePlumber's saved user selections from overriding declarative priorities
        extraConfig."52-strict-priority-selection" = {
          "wireplumber.settings" = {
            "node.restore-default-targets" = false;
          };
        };
      };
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
    udev.extraRules = ''
      KERNEL=="rtc0", GROUP="audio"
      KERNEL=="hpet", GROUP="audio"
      DEVPATH=="/devices/virtual/misc/cpu_dma_latency", OWNER="root", GROUP="audio", MODE="0660"
    '';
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
    openvpn3.enable = lib.mkDefault true;
    amnezia-vpn.enable = lib.mkDefault true; # DPI resistant WireGuard
    fuse.enable = true;
    appimage.enable = true; # Run AppImages (may be a better way)
    appimage.binfmt = true; # Run AppImages seamlessly
    nix-ld.enable = true; # Run binaries, see: https://nixos-and-flakes.thiscute.world/best-practices/run-downloaded-binaries-on-nixos
    nix-ld.libraries = with pkgs; [ alsa-lib ];
    fuse.userAllowOther = true;
  };
  environment.systemPackages = with pkgs; [
    man-pages # Documentation
    man-pages-posix # Documentation
    gitmoji-cli # Use emojis in commit messages
    chawan # Modern terminal web browser TODO sandbox
    amneziawg-tools # CLI for Amnezia VPN
    hydra-cli # CLI for Hydra CI
    hydra-check # Quickly check derivation status in Hydra
    killall # Quickly kill corresponding names
    treecat # Dir structure <-> ASCII representation
    nss # Security tools
  ];
}
