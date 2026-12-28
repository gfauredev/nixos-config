{
  config,
  lib,
  pkgs,
  pkgs-unstable,
  ...
}:
let
  inherit (import ../lib { inherit lib; }) readScript;
  local = [
    "127.0.0.1" # Local IPv4 (Blocky)
    "::1" # Local IPv6 (Blocky)
  ];
  # Modern European public DNS
  dns4eu.ip.unfiltered = [
    "2a13:1001::86:54:11:100" # IPv6
    "86.54.11.100" # IPv4
    "2a13:1001::86:54:11:200" # IPv6
    "86.54.11.200" # IPv4
  ];
  dns4eu.doh.unfiltered = "unfiltered.joindns4.eu/dns-query";
  dns4eu.dot.unfiltered = "unfiltered.joindns4.eu";
  dns4eu.ip.block-malware = [
    "2a13:1001::86:54:11:1" # IPv6
    "86.54.11.1" # IPv4
    "2a13:1001::86:54:11:201" # IPv6
    "86.54.11.201" # IPv4
  ];
  dns4eu.doh.block-malware = "protective.joindns4.eu/dns-query";
  dns4eu.dot.block-malware = "protective.joindns4.eu";
  dns4eu.ip.block-malware-add = [
    "2a13:1001::86:54:11:13" # IPv6
    "86.54.11.13" # IPv4
    "2a13:1001::86:54:11:213" # IPv6
    "86.54.11.213" # IPv4
  ];
  dns4eu.doh.block-malware-add = "noads.joindns4.eu/dns-query";
  dns4eu.dot.block-malware-add = "noads.joindns4.eu";
  # French nonprofit public DNS (reference)
  # fdn.ip.unfiltered = ["2001:910:800::12" "80.67.169.12" "2001:910:800::40" "80.67.169.40"];
  # fdn.doh.unfiltered = ["ns0.fdn.fr/dns-query" "ns1.fdn.fr/dns-query"];
  # fdn.dot.unfiltered = ["ns0.fdn.fr" "ns1.fdn.fr"];
  # Privacy oriented Sweden public DNS
  mullvad.ip.unfiltered = [
    "2a07:e340::2"
    "194.242.2.2"
  ];
  mullvad.doh.unfiltered = "dns.mullvad.net/dns-query"; # Port 443
  mullvad.dot.unfiltered = "dns.mullvad.net"; # Port 853
  mullvad.ip.block-add = [
    "2a07:e340::3"
    "194.242.2.3"
  ];
  mullvad.doh.block-add = "adblock.dns.mullvad.net/dns-query"; # Port 443
  mullvad.dot.block-add = "adblock.dns.mullvad.net"; # Port 853
  mullvad.ip.block-malware-add = [
    "2a07:e340::4"
    "194.242.2.4"
  ];
  mullvad.doh.block-malware-add = "base.dns.mullvad.net/dns-query"; # Port 443
  mullvad.dot.block-malware-add = "base.dns.mullvad.net"; # Port 853
  # Swiss nonprofit public DNS (may block users from France)
  quad9.ip.unfiltered = [
    "2620:fe::10"
    "9.9.9.10"
    "2620:fe::fe:10"
    "149.112.112.10"
  ];
  quad9.doh.unfiltered = "dns10.quad9.net/dns-query";
  quad9.dot.unfiltered = "dns10.quad9.net";
  quad9.ip.block-malware = [
    "2620:fe::fe"
    "9.9.9.9"
    "2620:fe::9"
    "149.112.112.112"
  ];
  quad9.doh.block-malware = "dns.quad9.net/dns-query";
  quad9.dot.block-malware = "dns.quad9.net";
  # Fast American public DNS
  # cloudflare.ip.unfiltered = [ "2606:4700:4700::1111" "1.1.1.1" "2606:4700:4700::1001" "1.0.0.1" ];
  # cloudflare.doh.unfiltered = [ "one.one.one.one/dns-query" "cloudflare-dns.com/dns-query" ];
  # cloudflare.dot.unfiltered = [ "one.one.one.one" "cloudflare-dns.com" ];
  # Independent DNS: shaft.ip.unfiltered = [ "2001:bc8:2c86:853::853" ]; # dns.shaftinc.fr
  # Blocky upstream formats: [net:]host[:port][/path], accept a string or a list
  doh = hosts: map (host: "https://${host}") (lib.toList hosts); # Port 443
  dot = hosts: map (host: "tcp-tls:${host}") (lib.toList hosts); # Port 853
  # Encrypted ad-blocking DNS tiers tried in order before falling back to AP DNS
  # 2 DoH + 1 DoT upstreams (3 × 1.5s = 4.5s < resolv.conf timeout:6) raise the bar against port-443/SNI blocking
  # NOTE strategy = "parallel_best" cannot be used with dns.provided in the same group because it
  # races 2 random upstreams and would leak queries to plaintext AP DNS on normal networks
  # Public defaults of dns.upstreams.{filtered,unfiltered} (system/option.nix), overridable by the private flake
  dns.public.filtered =
    doh dns4eu.doh.block-malware-add
    ++ doh mullvad.doh.block-malware-add
    ++ dot quad9.dot.block-malware;
  dns.public.unfiltered =
    doh dns4eu.doh.unfiltered ++ doh mullvad.doh.unfiltered ++ dot quad9.dot.unfiltered;
  # Same Blocky with only unfiltered upstreams, run by `dns-unfiltered` for a while (see systemd.services below)
  blockyUnfilteredConfig = (pkgs.formats.yaml { }).generate "blocky-unfiltered.yaml" (
    lib.recursiveUpdate config.services.blocky.settings {
      upstreams.groups.default = config.dns.upstreams.unfiltered ++ dns.provided;
    }
  );
  dnsUnfiltered = pkgs.writeShellApplication {
    name = "dns-unfiltered";
    runtimeInputs = [
      pkgs.gawk
      pkgs.systemd
    ];
    text = readScript ./script/dns-unfiltered.sh;
  };
  # systemd-resolved stub, which only knows per-link DNS (DHCP/AP provided, VPN pushed)
  dns.provided = [ "tcp+udp:127.0.0.53" ];
in
{
  imports = [
    ./option.nix
    ./module/sops.nix # Encrypted secrets (only active when secrets.sopsFile is set)
    ./module/trusted-networks.nix # Per-profile `trusted = true` on NetworkManager ensureProfiles
    ./module/install-fact.nix # Read by the live ISO installer (cfg) & nix-cache-export before wiping a disk
  ];

  nix.settings = {
    experimental-features = [
      "nix-command"
      "flakes"
      # To enable when widely supported: "ca-derivations"
    ];
    # Appends after cache.nixos.org (priority 40) so official NixOS binary cache lookups are never hindered.
    # gfauredev.cachix.org proxies upstream Cachix caches (nix-community, devenv), so all three signing keys must be trusted.
    extra-substituters = [
      "https://gfauredev.cachix.org"
      "https://nix-community.cachix.org"
    ];
    trusted-substituters = [
      "https://cache.nixos.org"
      "https://gfauredev.cachix.org"
      "https://nix-community.cachix.org"
    ];
    extra-trusted-public-keys = [
      "gfauredev.cachix.org-1:mGOZ5I0bDVatgwLhbuTasIiWpVjgCyMFjfIZEPjmQfM="
      "nix-community.cachix.org-1:mB9FSh9qf2dCimDSUo8Zy7bkq5CX+/rkCWyvRCYg3Fs="
      "devenv.cachix.org-1:w1cLUi8dv3hnoSPGAuibQv+f9TZLr6cv/Hm9XgU50cw="
    ]
    ++ config.offlineCache.publicKeys; # Offline installs & updates from a nix-cache-export directory
    builders-use-substitutes = true;
    max-jobs = lib.mkDefault 4; # Never start more than 16 processes
    cores = lib.mkDefault 4; # Never start more than 16 processes
    narinfo-cache-negative-ttl = 60; # Check caches more frequently
    min-free = "4G";
    max-free = "16G";
    allowed-users = [
      "@nix"
      "@wheel"
    ];
    trusted-users = [ ]; # No trusted users (root always)
    download-buffer-size = 268435456; # 256MiB, increased to reduce build times
    fallback = true; # Build from source if a binary substitute fails
    connect-timeout = 8; # Quickly go offline if substitute not reachable without premature source fallback
    stalled-download-timeout = 30; # Avoid falling back to source builds on transient stalls
    download-attempts = 3; # Quickly go offline if substitute not reachable
    build-dir = "/nix/var/nix/builds"; # Keep Nix builds off noexec /tmp
    # netrc-file = "/etc/nix/netrc"; # Owned by root:root, mode 600
  };
  # Public key of the offline binary cache signed by nix-cache-export, trusted by hosts & live ISO
  offlineCache.publicKeys = lib.mkDefault [
    "offline-cache-1:yA5zkGzKxPhOb+IcrzXAR4mK0NRBzwniDp+0jU3f8AI="
  ];
  systemd = {
    tmpfiles.rules = [ "d /nix/var/nix/builds 0755 root root -" ];
    # Hard cap only: past MemoryMax the kernel OOM-kills the biggest build process inside this cgroup.
    # No MemoryHigh, because its reclaim throttling raises this cgroup's memory PSI to near 100%.
    # That would make systemd-oomd (pressure based) kill the whole nix-daemon and every running build
    # (and the nixos-rebuild/home-manager client) instead of letting a big build finish slowly.
    services.nix-daemon.serviceConfig = {
      MemoryMax = lib.mkDefault "80%";
      OOMScoreAdjust = 500; # Sacrifice Nix builds before interactive desktop apps under memory pressure
    };
  };

  boot = {
    # Enable SysRq keys (reboot/off:128, remount-ro:32, sync:16)
    kernel.sysctl = {
      "kernel.sysrq" = 176; # sync, remount read-only, reboot/poweroff (no kill/unraw)
      # Kernel hardening
      "kernel.kptr_restrict" = 2;
      "kernel.dmesg_restrict" = 1;
      "kernel.yama.ptrace_scope" = 1;
      "kernel.unprivileged_bpf_disabled" = 1;
      "net.core.bpf_jit_harden" = 2;
      "kernel.kexec_load_disabled" = 1;
      "fs.suid_dumpable" = 0;
      "fs.protected_fifos" = 2;
      "fs.protected_regular" = 2;
      "dev.tty.legacy_tiocsti" = 0; # Prevent TIOCSTI keystroke injection across privilege/sandbox boundaries
      # Network stack hardening (rp_filter=2 loose mode for WireGuard/VPN compatibility)
      "net.ipv4.conf.all.rp_filter" = 2;
      "net.ipv4.conf.default.rp_filter" = 2;
      "net.ipv4.conf.all.accept_redirects" = 0;
      "net.ipv4.conf.default.accept_redirects" = 0;
      "net.ipv4.conf.all.secure_redirects" = 0;
      "net.ipv4.conf.default.secure_redirects" = 0;
      "net.ipv6.conf.all.accept_redirects" = 0;
      "net.ipv6.conf.default.accept_redirects" = 0;
      "net.ipv4.conf.all.send_redirects" = 0;
      "net.ipv4.conf.default.send_redirects" = 0;
      "net.ipv4.conf.all.accept_source_route" = 0;
      "net.ipv4.conf.default.accept_source_route" = 0;
      "net.ipv6.conf.all.accept_source_route" = 0;
      "net.ipv6.conf.default.accept_source_route" = 0;
      "net.ipv4.tcp_syncookies" = 1;
      "net.ipv4.icmp_ignore_bogus_error_responses" = 1;
    };
    # Blacklist rarely used, historically vulnerable network protocols & legacy filesystems, which any local process
    # could otherwise get loaded (by opening a socket of that family…)
    blacklistedKernelModules = [
      "dccp"
      "sctp"
      "rds"
      "tipc"
      "ax25"
      "netrom"
      "x25"
      "rose"
      "decnet"
      "econet"
      "af_802154"
      "ipx"
      "appletalk"
      "atm"
      "rxrpc" # AFS
      "kcm"
      "smc"
      "phonet"
      "llc2"
      "caif_socket"
      "af_key" # Legacy IPsec key management, replaced by Netlink XFRM
      # Traffic schedulers nothing here uses, which any user can load & configure in a user + network namespace.
      # sch_drr: public root exploit without fixed kernel yet (2026-12, https://nasm.re/posts/linux-lpe)
      "sch_drr"
      "sch_ets"
      "sch_hfsc"
      "sch_multiq"
      "sch_qfq"
      "cramfs"
      "freevxfs"
      "jffs2"
      "hfs"
      "hfsplus"
    ];
    # The kernel requests it by its own name, which blacklisting doesn't prevent (only aliases)
    extraModprobeConfig = "install algif_aead ${pkgs.coreutils}/bin/false";
    supportedFilesystems = [
      "btrfs" # To try: "bcachefs" "zfs"
      "cifs" # SMB3 / CIFS network mounts (also pulls cifs-utils into system.fsPackages)
    ];
    swraid.enable = lib.mkDefault false; # FIX for some issue with mdadm
    zfs.forceImportRoot = false; # FIX data loss risk
  };

  console.keyMap = "fr-bepo";
  time.hardwareClockInLocalTime = lib.mkDefault false; # True for compatibility with Window$

  users = {
    defaultUserShell = pkgs.dash; # Only allow dash shell, reduce attack surface
    mutableUsers = false;
    users = config.user-def.users // {
      root = {
        hashedPassword = null; # Disable root login
        password = null; # Disable root login
      };
    };
  };

  networking = {
    nameservers = local; # Blocky, see services.blocky
    wireguard.enable = lib.mkDefault true;
    networkmanager = {
      enable = lib.mkDefault true;
      # Give DHCP/AP provided DNS to systemd-resolved per link, Blocky only uses it as last resort
      dns = lib.mkForce "systemd-resolved";
      plugins = [ pkgs.networkmanager-openvpn ];
      ethernet.macAddress = lib.mkDefault "random";
      wifi.macAddress = lib.mkDefault "stable-ssid";
      # Random/stable-SSID MACs are pointless if every DHCP request carries the fixed hostname
      # (trusted-networks profiles opt back in: nm-trusted-hostname in system/module/pc.nix)
      settings.connection = {
        "ipv4.dhcp-send-hostname" = lib.mkDefault 0;
        "ipv6.dhcp-send-hostname" = lib.mkDefault 0;
      };
    };
    nftables.enable = lib.mkDefault true;
    # Strict nftables rpfilter (default true) drops replies of fwmark policy-routed full tunnels
    # (NetworkManager WireGuard/ProtonVPN, AmneziaWG, wg-quick): loose still drops unroutable sources
    firewall = {
      checkReversePath = lib.mkDefault "loose";
      # Never drop replies to established/related VPN flows (e.g. WireGuard/OpenVPN endpoints under
      # fwmark policy routing) or packets arriving on VPN tunnel interfaces
      extraReversePathFilterRules = ''
        ct state established,related accept
        iifname { "wg*", "awg*", "amn*", "nym*", "proton*", "mullvad*", "tun*", "tap*" } accept
      '';
      # Automatically allow UDP listenPorts of any declaratively configured WireGuard interfaces
      allowedUDPPorts = lib.unique (
        lib.filter (p: p != null) (
          map (i: i.listenPort or null) (
            builtins.attrValues config.networking.wireguard.interfaces
            ++ builtins.attrValues config.networking.wg-quick.interfaces
          )
        )
      );
    };
  };

  services = {
    # Hardened SMB3-only defaults whenever Samba file sharing is enabled (trusted-networks on PCs, LAN on servers)
    samba = {
      openFirewall = lib.mkDefault false; # Never expose TCP/445 globally; gated to trusted-networks (PCs) or LAN (servers)
      nmbd.enable = lib.mkDefault false; # Disable legacy NetBIOS name daemon (SMB3 on TCP/445 only)
      winbindd.enable = lib.mkDefault false; # Keep lean unless AD/Winbind explicitly enabled
      settings.global = {
        "security" = lib.mkDefault "user";
        "client min protocol" = lib.mkDefault "SMB3";
        "client smb encrypt" = lib.mkDefault "desired";
        "server min protocol" = lib.mkDefault "SMB3";
        "server signing" = lib.mkDefault "mandatory";
        "smb encrypt" = lib.mkDefault "required";
        "disable netbios" = lib.mkDefault "yes";
        "smb ports" = lib.mkDefault "445";
        "map to guest" = lib.mkDefault "never";
      };
    };

    # Local DNS resolver: encrypted → AP provided (captive portals), private/VPN via resolved
    blocky = {
      enable = lib.mkDefault true;
      settings = {
        ports.dns = map (ip: if lib.hasInfix ":" ip then "[${ip}]:53" else "${ip}:53") local;
        upstreams = {
          # NOTE: Keeping dns.provided in groups.default permits silent active downgrade to plaintext AP/DHCP DNS
          # (including on servers) if an on-path attacker blocks/RSTs the encrypted upstreams (accepted captive-portal trade-off)
          strategy = "strict"; # In order: encrypted DoH/DoT first, AP/VPN DNS only when unreachable
          timeout = "1500ms"; # 3 × 1.5s = 4.5s to reach captive-portal fallback under resolv.conf timeout:6
          init.strategy = "fast"; # Don’t block or fail boot when offline
          groups.default = config.dns.upstreams.filtered ++ dns.provided;
        };
        # Route LAN/private/VPN domains directly to per-link resolved (no public DNS leak or NXDOMAIN trap)
        conditional = {
          fallbackUpstream = false;
          mapping =
            let
              resolved = builtins.head dns.provided;
              defaultPrivateDomains = [
                "lan"
                "local"
                "localdomain"
                "home.arpa"
                "internal"
                "corp"
                "intranet"
                # Private reverse zones only: whole in-addr.arpa/ip6.arpa would send PTR lookups
                # of every public IP to the AP/DHCP resolver in plaintext
                "10.in-addr.arpa" # 10.0.0.0/8
                "168.192.in-addr.arpa" # 192.168.0.0/16
                "254.169.in-addr.arpa" # 169.254.0.0/16 link-local
                "d.f.ip6.arpa" # fd00::/8 ULA
                "8.e.f.ip6.arpa" # fe80::/10 link-local
                "9.e.f.ip6.arpa"
                "a.e.f.ip6.arpa"
                "b.e.f.ip6.arpa"
              ]
              ++ map (n: "${toString n}.172.in-addr.arpa") (lib.range 16 31) # 172.16.0.0/12
              ++ map (n: "${toString n}.100.in-addr.arpa") (lib.range 64 127); # 100.64.0.0/10 CGNAT
            in
            lib.genAttrs (defaultPrivateDomains ++ config.dns.privateDomains) (_: resolved);
        };
        # Resolve DoH/DoT upstreams hostnames across independent providers with pinned IPs (never system resolver: loop)
        bootstrapDns = [
          {
            upstream = builtins.head (doh dns4eu.doh.unfiltered);
            ips = dns4eu.ip.unfiltered;
          }
          {
            upstream = builtins.head (doh mullvad.doh.unfiltered);
            ips = mullvad.ip.unfiltered;
          }
          {
            upstream = builtins.head (dot dns4eu.dot.unfiltered);
            ips = dns4eu.ip.unfiltered;
          }
        ];
        caching = {
          maxTime = "5m"; # Short, don’t keep captive portal answers for long
          cacheTimeNegative = "1m"; # Short, don’t keep captive portal NXDOMAINs for long
          prefetching = true; # Refresh popular names in the background
        };
        queryLog.type = "none"; # Don’t log queries
        log.level = "warn";
      };
    };

    # Only knows per-link DNS (DHCP/AP provided, VPN pushed), Blocky’s last resort upstream
    resolved = {
      enable = lib.mkDefault true; # Also enabled by amnezia-vpn
      settings.Resolve = {
        DNS = lib.mkForce [ ]; # No global DNS, would loop through Blocky
        FallbackDNS = [ ]; # No built-in Google/Cloudflare fallback
        DNSSEC = false; # Breaks with captive portals and lying DNS
        LLMNR = false; # Don’t leak names on the LAN
        MulticastDNS = false; # Avoid competing with Avahi or leaking mDNS on untrusted networks
      };
    };
  };

  dns.upstreams = {
    filtered = lib.mkDefault dns.public.filtered;
    unfiltered = lib.mkDefault dns.public.unfiltered;
  };
  # `dns-unfiltered [MINUTES]`: unfiltered encrypted upstreams for a while (15 min by default), e.g. for a site a
  # filtering resolver wrongly blocks, filtering Blocky comes back when it ends, fails or is stopped
  systemd.services."blocky-unfiltered@" = lib.mkIf config.services.blocky.enable {
    description = "Blocky DNS proxy with unfiltered upstreams for %i minutes";
    conflicts = [ "blocky.service" ];
    after = [ "blocky.service" ]; # Starts once the conflicting filtered Blocky has stopped (ports 53 free)
    serviceConfig = config.systemd.services.blocky.serviceConfig // {
      ExecStart = "${pkgs.coreutils}/bin/timeout --preserve-status %im ${lib.getExe config.services.blocky.package} --config ${blockyUnfilteredConfig}";
      ExecStopPost = "+${pkgs.systemd}/bin/systemctl --no-block start blocky.service";
      SuccessExitStatus = [
        "SIGTERM"
        143 # Blocky stopped by timeout --preserve-status
      ];
      Restart = "no";
    };
  };

  # Remove systemd-resolved NSS module ("resolve"), which would bypass Blocky
  system.nssDatabases.hosts = lib.mkIf config.services.blocky.enable (
    lib.mkForce (
      [ "mymachines" ]
      ++ lib.optional config.services.avahi.nssmdns4 "mdns4_minimal [NOTFOUND=return]"
      ++ [
        "files"
        "myhostname"
        "dns"
      ]
      ++ lib.optional config.services.avahi.nssmdns4 "mdns4"
    )
  );

  security = {
    sudo.enable = lib.mkIf config.security.sudo-rs.enable (lib.mkForce false);
    sudo-rs = {
      enable = lib.mkDefault true; # Memory-safe Rust sudo implementation
      execWheelOnly = lib.mkDefault true; # Only @wheel members may execute sudo
    };
  };

  programs = {
    git.enable = lib.mkForce true; # MANDATORY
    neovim.enable = lib.mkDefault false; # Helix instead
    git = {
      lfs.enable = true;
      config.init.defaultBranch = "main";
    };
  };

  environment = {
    etc = {
      # Enforce SMB3 minimum for smbclient/gvfs even when local Samba server is disabled
      "samba/smb.conf" = lib.mkIf (!config.services.samba.enable) {
        text = ''
          [global]
            client min protocol = SMB3
            client smb encrypt = desired
        '';
      };
      # Kernel request-key upcalls for CIFS/SMB3 (SPNEGO/Kerberos auth, DFS DNS resolution, ID mapping)
      "request-key.conf".text = ''
        create cifs.spnego * * ${pkgs.cifs-utils}/bin/cifs.upcall %k
        create dns_resolver * * ${pkgs.cifs-utils}/bin/cifs.upcall %k
        create cifs.idmap * * ${pkgs.cifs-utils}/bin/cifs.idmap %k
      '';
      # Everything goes through Blocky, never directly to resolved (thus AP provided DNS)
      "resolv.conf" = lib.mkIf config.services.blocky.enable {
        source = lib.mkForce (
          pkgs.writeText "resolv.conf" ''
            ${lib.concatMapStrings (ip: "nameserver ${ip}\n") local}options edns0 timeout:6 attempts:2
          ''
        );
      };
    };
    pathsToLink = [ "/share/fish" ]; # Expose system packages' Fish vendor completions to Nushell/Carapace
    shells = with pkgs; [ dash ]; # Only allowed login shell
    binsh = "${pkgs.dash}/bin/dash"; # Light POSIX shell
    defaultPackages = lib.mkForce [ ]; # Remove default packages
    systemPackages =
      lib.optional config.services.blocky.enable dnsUnfiltered # Unfiltered DNS for a while
      ++ (with pkgs; [
        # Shell utilities
        pkgs-unstable.helix # Post-modern modal text editor (matches home-manager to avoid duplicate build)
        dash # Only login and script shell
        ov # Modern pager
        hexyl # hex viewer
        sd # Intuitive find & replace
        grex # Regex generator from test cases
        moreutils # Additional Unix utilities
        convmv # Converts filenames from one encoding to another
        cpulimit # Limit CPU usage of a command
        # Hardware & disks monitoring
        lm_sensors # get temps
        acpi # Information about hardware
        sysstat # Monitoring CLI tools
        nix-tree # Find Nix dependencies
        dysk # Global disk usage
        dust # Detailed disk usage of a directory
        bottom # Dashboard with hardware usage, processes…
        nix-du # Determine which gc-roots take space
        lsof # List opened files (remember, everything’s a file here)
        usbutils # lsusb command
        pciutils # lspci command
        # Remote control & lightweight CLI web browsing (rescue-friendly)
        rsync # Copy through network & with superpowers
        lynx # Lightweight CLI web browser (no heavy Firefox closure in live ISO)
        sshfs # Mount ssh remote
        wakelan # Send magic packet to wake WoL devices
        # Network monitoring & Encryption
        gping # Ping with a graph
        tcpdump # Dump network packets
        dhcpdump # DHCP debugging
        inetutils # Things like FTP command
        nmap # Scan ports
        doggo # CLI DNS Client
        age # Modern encryption
        ssh-to-age # Converter between SSH keys and age
        socat # Multipurpose relay (like netcat but better)
        # FS
        cifs-utils # mount.cifs / mount.smb3 / cifscreds / smbinfo
        keyutils # Kernel keyring utilities for CIFS upcalls
        exfat # USB sticks filesystem
        ntfs3g # Window$s filesystem
        squashfsTools
        # (De)Compression
        libarchive # Multiformat smart (de)compression utility
        gzip
        bzip2
        xz
        zstd
        lz4
        brotli
      ]);
  };
}
