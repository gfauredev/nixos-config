{
  config,
  lib,
  pkgs,
  ...
}: # Personal Computer
let
  inherit (import ../../lib { inherit lib; }) readScript;
  trusted = config.trusted-networks;
  ensureProfilesUnit = lib.optional (
    config.networking.networkmanager.ensureProfiles.profiles != { }
  ) "NetworkManager-ensure-profiles.service";
  ipv4Subnets = builtins.filter (s: !(lib.hasInfix ":" s)) trusted.subnets;
  ipv6Subnets = builtins.filter (lib.hasInfix ":") trusted.subnets;
  lanPortsTcp = if config.services.samba.enable then "{ 445, 22000 }" else "{ 22000 }"; # SMB3 (when enabled), Syncthing sync
  lanPortsUdp = "{ 5353, 21027, 22000 }"; # Avahi mDNS, Syncthing discovery & sync

  trustedUuidsFile = pkgs.writeText "trusted-uuids" (
    lib.concatStringsSep "\n" (lib.unique trusted.uuids) + "\n"
  );
  trustedSubnetsFile = pkgs.writeText "trusted-subnets" (
    lib.concatStringsSep "\n" trusted.subnets + "\n"
  );

  # Event-driven reconciler:
  # - Dynamically populates nftables set `trusted-lan-ifaces` from active NetworkManager connection UUIDs
  # - Starts/stops user syncthing.service strictly when connected to a trusted network
  syncthingGate = pkgs.writeShellApplication {
    name = "syncthing-gate";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.gawk
      pkgs.gnugrep
      pkgs.iproute2
      pkgs.networkmanager
      pkgs.nftables
      pkgs.systemd
      pkgs.util-linux # runuser
    ];
    runtimeEnv = {
      TRUSTED_UUIDS_FILE = lib.optionalString (trusted.uuids != [ ]) "${trustedUuidsFile}";
      TRUSTED_SUBNETS_FILE = lib.optionalString (trusted.subnets != [ ]) "${trustedSubnetsFile}";
      TRUSTED_INTERFACES = lib.concatStringsSep " " trusted.interfaces;
    };
    text = readScript ./script/syncthing-gate.sh;
  };
in
{
  imports = [
    ./machine.nix # Config for actual machines, not VMs, ISOs…
    ./remap.nix # Remaps for PC usability
    ./print-scan.nix # Printing & scanning service
    ./i18n.nix # Internationalization
    ./nym.nix # NymVPN daemon and CLI
  ];

  # Start window managers at login on first TTYs (dash login shell reads /etc/profile)
  environment.loginShellInit = builtins.readFile ./script/login-manager.sh;

  filesystem.execHomeDirs = [
    "author"
    ".arduino15"
    ".arduinoIDE"
    ".bun"
    ".cargo"
    ".npm"
    ".local/bin"
    ".local/share/bottles"
    ".local/share/Steam"
    ".local/share/flatpak"
  ];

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
      login.fprintAuth = false; # Password login unlocks GNOME Keyring via pam_gnome_keyring
      hyprlock.fprintAuth = false; # Hyprlock uses native parallel D-Bus fprintd auth (pam_fprintd would fight over the reader)
      sudo.fprintAuth = lib.mkDefault config.services.fprintd.enable;
      sudo-i.fprintAuth = lib.mkDefault config.services.fprintd.enable;
    };
    loginLimits = [
      {
        domain = "@audio";
        item = "rtprio";
        type = "-";
        value = "70"; # Enough for DAW/JACK while staying below kernel IRQ/watchdog/rtkit priorities
      }
      {
        domain = "@audio";
        item = "memlock";
        type = "-";
        value = "unlimited"; # Required for low-latency DAW/JACK audio buffers
      }
    ];
  };
  users.groups = {
    plugdev = { };
    mtp = { };
    wg = { };
  };

  # Direct LAN transfers for Syncthing (22000 sync, 21027 discovery) and SMB3 (445 when services.samba.enable)
  # Restricted strictly to networks declared in `trusted-networks` (closed by default on untrusted Wi-Fi)
  networking = {
    nftables.tables."nixos-fw".content = lib.mkIf (trusted.uuids != [ ]) (
      lib.mkBefore ''
        set trusted-lan-ifaces {
          comment "Active interfaces on trusted NetworkManager connection UUIDs"
          type ifname
        }
      ''
    );
    firewall = {
      enable = lib.mkDefault true;
      extraInputRules = lib.concatStringsSep "\n" (
        lib.optionals (trusted.uuids != [ ]) [
          "iifname @trusted-lan-ifaces tcp dport ${lanPortsTcp} accept"
          "iifname @trusted-lan-ifaces udp dport ${lanPortsUdp} accept"
        ]
        ++ lib.optionals (ipv4Subnets != [ ]) [
          "ip saddr { ${lib.concatStringsSep ", " ipv4Subnets} } tcp dport ${lanPortsTcp} accept"
          "ip saddr { ${lib.concatStringsSep ", " ipv4Subnets} } udp dport ${lanPortsUdp} accept"
        ]
        ++ lib.optionals (ipv6Subnets != [ ]) [
          "ip6 saddr { ${lib.concatStringsSep ", " ipv6Subnets} } tcp dport ${lanPortsTcp} accept"
          "ip6 saddr { ${lib.concatStringsSep ", " ipv6Subnets} } udp dport ${lanPortsUdp} accept"
        ]
        ++ lib.concatMap (iface: [
          ''iifname "${iface}" tcp dport ${lanPortsTcp} accept''
          ''iifname "${iface}" udp dport ${lanPortsUdp} accept''
        ]) trusted.interfaces
      );
    };
    networkmanager.dispatcherScripts = [
      {
        source = pkgs.writeShellScript "90-syncthing-gate" ''
          case "$2" in
            up|down|connectivity-change|vpn-up|vpn-down)
              ${lib.getExe syncthingGate} || true
              ;;
          esac
        '';
        type = "basic";
      }
    ];
  };
  services = {
    flatpak.enable = true;
    fstrim.enable = lib.mkDefault true; # Trim SSDs (better lifespan)
    fwupd.enable = lib.mkDefault true; # Update firmwares
    localtimed.enable = lib.mkDefault false; # Avoid background Wi-Fi BSSID geolocation (use manual `tz`)
    nym-vpnd.enable = lib.mkDefault true; # Nym mixnet / multi-hop AmneziaWG VPN daemon
    logind.settings.Login = {
      HandlePowerKey = "suspend";
      HandlePowerKeyLongPress = "reboot";
      PowerKeyIgnoreInhibited = true; # Ensure single power press suspends even when inhibitors are active
      HoldoffTimeoutSec = "5s"; # Short post-resume holdoff so deliberate presses suspend promptly
    };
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
      # jack.enable = lib.mkForce true; # DEPRECATED Use the `pw-jack` wrapper instead
      pulse.enable = true; # Support previous audio system
      # Sandboxed apps get pulse/native (home/module/sandbox.nix `sockets.pulse`): with module loading, any client
      # could load module-ladspa-sink with an absolute plugin path (dlopen'ed unsandboxed in pipewire-pulse) or
      # tunnel/RTP/TCP modules running in the host network namespace (pipewire-pulse checks no per-client permission)
      extraConfig.pipewire-pulse."60-no-module-loading"."pulse.properties"."pulse.allow-module-loading" =
        false;
    };
    geoclue2.enable = lib.mkDefault false; # Disabled to avoid periodic Wi-Fi BSSID uploads
    hardware.bolt.enable = lib.mkDefault false; # Thunderbolt devices manager
    gvfs.enable = lib.mkDefault true; # SMB3/Samba client
    smartd.notifications.systembus-notify.enable = true; # Desktop SMART failure notifications
    udev.extraRules = ''
      KERNEL=="rtc0", GROUP="audio"
      KERNEL=="hpet", GROUP="audio"
      DEVPATH=="/devices/virtual/misc/cpu_dma_latency", OWNER="root", GROUP="audio", MODE="0660"
    ''
    + lib.optionalString (trusted.interfaces != [ ]) (
      "\n"
      + lib.concatMapStringsSep "\n" (iface: ''
        SUBSYSTEM=="net", ACTION=="add|remove", KERNEL=="${iface}", RUN+="${pkgs.systemd}/bin/systemctl --no-block start syncthing-gate.service"
      '') trusted.interfaces
      + "\n"
    );
  };
  # Allow system Flatpaks to execute despite noexec on / (and persist across reboots under root impermanence)
  fileSystems."/var/lib/flatpak" =
    let
      imp = config.filesystem.impermanence;
    in
    {
      depends = [ (if imp.enable then imp.persistPath else "/") ];
      device = if imp.enable then "${imp.persistPath}/var/lib/flatpak" else "/var/lib/flatpak";
      fsType = "none";
      options = [
        "bind"
        "exec"
        "nodev"
        "nosuid"
        "noatime"
        "nofail"
        "x-systemd.requires=create-flatpak-dir.service"
        "x-systemd.after=create-flatpak-dir.service"
      ];
    };

  systemd = {
    services = {
      # Pre-create /var/lib/flatpak (and persistent backing dir when impermanent) before local-fs.target
      create-flatpak-dir =
        let
          imp = config.filesystem.impermanence;
          flatpakSrc = if imp.enable then "${imp.persistPath}/var/lib/flatpak" else "/var/lib/flatpak";
        in
        {
          description = "Create /var/lib/flatpak mountpoint before bind-mounting";
          after = lib.optional imp.enable "${
            lib.removePrefix "/" (builtins.replaceStrings [ "/" ] [ "-" ] imp.persistPath)
          }.mount";
          requires = lib.optional imp.enable "${
            lib.removePrefix "/" (builtins.replaceStrings [ "/" ] [ "-" ] imp.persistPath)
          }.mount";
          before = [ "local-fs.target" ];
          wantedBy = [ "local-fs.target" ];
          unitConfig.DefaultDependencies = false;
          serviceConfig = {
            Type = "oneshot";
            RemainAfterExit = true;
            ExecStart = "${pkgs.coreutils}/bin/install -d -m 0755 -o root -g root /var/lib/flatpak ${lib.escapeShellArg flatpakSrc}";
          };
        };
      # Re-populate dynamic @trusted-lan-ifaces asynchronously whenever nftables starts/restarts or reloads
      nftables.serviceConfig = lib.mkIf (trusted.uuids != [ ]) {
        ExecStartPost = lib.mkAfter [
          "-${pkgs.systemd}/bin/systemctl --no-block start syncthing-gate.service"
        ];
        ExecReload = lib.mkAfter [
          "-${pkgs.systemd}/bin/systemctl --no-block start syncthing-gate.service"
        ];
      };
      syncthing-gate =
        let
          resumeTargets = [
            "suspend.target"
            "hibernate.target"
            "hybrid-sleep.target"
            "suspend-then-hibernate.target"
          ];
        in
        {
          description = "Reconcile trusted-network nftables set and user Syncthing service";
          after = [
            "NetworkManager.service"
            "nftables.service"
          ]
          ++ ensureProfilesUnit
          ++ resumeTargets;
          wantedBy = [ "multi-user.target" ] ++ resumeTargets;
          serviceConfig = {
            Type = "oneshot";
            ExecStart = lib.getExe syncthingGate;
          };
        };
      # Global NetworkManager default is to send no DHCP hostname (system/default.nix): opt trusted Wi-Fi/Ethernet
      # profiles back in (router device names, <hostname>.lan DNS), reset any other profile to that default
      nm-trusted-hostname = lib.mkIf (trusted.uuids != [ ]) {
        description = "Send DHCP hostname only on trusted NetworkManager connections";
        after = [ "NetworkManager.service" ] ++ ensureProfilesUnit;
        wants = [ "NetworkManager.service" ];
        wantedBy = [ "multi-user.target" ];
        restartTriggers = [ trustedUuidsFile ];
        path = [
          pkgs.gnugrep
          pkgs.networkmanager
        ];
        serviceConfig = {
          Type = "oneshot";
          RemainAfterExit = true;
        };
        # Applies from the next activation of each profile (an already active lease is left untouched)
        environment.TRUSTED_UUIDS_FILE = "${trustedUuidsFile}";
        script = readScript ./script/nm-trusted-hostname.sh;
      };
      # Propagate cgroup v2 MemoryLow floor across the PID 1 -> user@.service boundary so session.slice is actually protected
      "user@".serviceConfig.MemoryLow = "512M";
    };
    slices = {
      "user".sliceConfig.MemoryLow = "512M";
      "user-" = {
        overrideStrategy = "asDropin";
        sliceConfig.MemoryLow = "512M";
      };
    };
    user.services = {
      # Connect PAM-started `gnome-keyring-daemon --login` to session D-Bus before it times out on non-GNOME compositors
      gnome-keyring-init = {
        description = "Attach PAM-unlocked GNOME Keyring daemon to graphical session D-Bus";
        partOf = [ "graphical-session.target" ];
        after = [ "graphical-session-pre.target" ];
        wantedBy = [ "graphical-session.target" ];
        serviceConfig = {
          Type = "oneshot";
          RemainAfterExit = true;
          ExecStart = "/run/wrappers/bin/gnome-keyring-daemon --start --components=secrets,pkcs11";
        };
      };
      syncthing-gate-login = {
        description = "Evaluate trusted-network Syncthing gate on user login";
        wantedBy = [ "default.target" ];
        # Once per user manager: switch-to-configuration starts default.target again on every rebuild, which would
        # re-run an exited oneshot (network changes are handled by the system-level gate)
        restartIfChanged = false;
        serviceConfig = {
          Type = "oneshot";
          RemainAfterExit = true;
          ExecStart = "${lib.getExe syncthingGate} --current-user";
        };
      };
    };
    oomd = {
      enable = true;
      enableRootSlice = true;
      enableSystemSlice = true; # Monitor system.slice so nix-daemon is sacrificed before interactive app.slice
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
          ManagedOOMMemoryPressureDurationSec = "20s"; # Let zswap/swap absorb brief PSI spikes before killing apps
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
  # Mount the document portal ($XDG_RUNTIME_DIR/doc) with the session instead of on first D-Bus use:
  # NixPak GUI sandboxes bind doc/by-app/<id> at launch and silently skip it if it isn't mounted yet
  systemd.user.services.xdg-document-portal = {
    wantedBy = [ "graphical-session.target" ];
    enableDefaultPath = false; # Preserve /run/wrappers/bin and UWSM-imported PATH on this drop-in
  };
  # Expose hyprland-session.target in /etc/systemd/user if start-hyprland is ever run without UWSM
  systemd.packages = [ config.programs.hyprland.package ];

  # dejavu_fonts, freefont_ttf, gyre-fonts, TrueType substitutes
  # liberation_ttf, unifont, noto-fonts-color-emoji
  fonts.enableDefaultPackages = true;
  programs = {
    hyprland = {
      enable = true; # Main Window Manager
      withUWSM = true; # Run in systemd session.slice / app.slice
    };
    niri = {
      enable = true; # Scrollable tiling alternative, started on the third TTY (script/login-manager.sh)
      useNautilus = false; # GTK file chooser, as with Hyprland
    };
    xwayland.enable = true; # Consider xwayland-satellite instead
    dconf.enable = true; # Recommended by virtualization wiki
    openvpn3.enable = lib.mkDefault true;
    amnezia-vpn.enable = lib.mkDefault true; # DPI resistant WireGuard
    fuse.enable = true;
    appimage.enable = true; # Run AppImages explicitly via `appimage-run`
    appimage.binfmt = false; # Avoid seamless execution of downloaded AppImages
    nix-ld.enable = true; # Run binaries, see: https://nixos-and-flakes.thiscute.world/best-practices/run-downloaded-binaries-on-nixos
    nix-ld.libraries = with pkgs; [ alsa-lib ];
  };
  environment.systemPackages = with pkgs; [
    man-pages # Documentation
    man-pages-posix # Documentation
    amneziawg-tools # CLI for Amnezia VPN
    glib # `gio mount smb://...` unprivileged GVFS mounts
    hydra-cli # CLI for Hydra CI
    hydra-check # Quickly check derivation status in Hydra
    killall # Quickly kill corresponding names
    treecat # Dir structure <-> ASCII representation
  ];
}
