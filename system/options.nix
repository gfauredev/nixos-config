{ config, lib, ... }:
let
  inherit (lib) mkOption types;
in
{
  options = {
    isServer = mkOption {
      type = types.bool;
      default = false;
      description = "Whether this host is a headless server (disables GUI-tied on-demand wrappers)";
    };
    offlineCache.publicKeys = mkOption {
      type = types.listOf types.str;
      default = [ ];
      example = [ "offline-cache-1:AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=" ];
      description = "Public keys of the offline binary caches signed by nix-cache-export (see README), trusted for substitution";
    };
    user-def = mkOption {
      type = types.submodule {
        freeformType = types.attrsOf types.anything;
        options = {
          users = mkOption {
            type = types.attrsOf (types.attrsOf types.anything);
            description = "Per-user NixOS user definitions";
          };
          users-extended = mkOption {
            type = types.attrsOf (
              types.submodule {
                freeformType = types.attrsOf types.anything;
                options = {
                  name = mkOption { type = types.str; };
                  home = mkOption { type = types.str; };
                  description = mkOption { type = types.str; };
                  email = mkOption { type = types.str; };
                };
              }
            );
            description = "Per-user definitions extended with Home Manager fields (email, etc.)";
          };
        };
      };
      description = "System user(s) definition(s)";
    };
    filesystem = {
      espDevice = mkOption {
        type = types.str;
        default = "/dev/nvme0n1p1";
        description = "EFI System Partition (/boot) block device path (prefer /dev/disk/by-uuid/...)";
      };
      luksDevice = mkOption {
        type = types.str;
        default = "/dev/nvme0n1p2";
        description = "Encrypted LUKS root partition block device path (prefer /dev/disk/by-uuid/...)";
      };
      cryptrootDevice = mkOption {
        type = types.str;
        default = "/dev/mapper/cryptroot";
        description = "Decrypted Btrfs root filesystem device path (prefer /dev/disk/by-uuid/...)";
      };
      disko.enable = mkOption {
        type = types.bool;
        default = true;
        description = "Declare partitions, LUKS2 and Btrfs subvolumes with disko (generates fileSystems & the destructive system.build.diskoScript); false keeps the *Device options above for hosts installed by hand";
      };
      disk = {
        model = mkOption {
          type = types.nullOr types.str;
          default = null;
          example = "WD_BLACK SN850X 2000GB";
          description = "Installation disk model (ID_MODEL as in /dev/disk/by-id, spaces allowed), set with serial in private config";
        };
        serial = mkOption {
          type = types.nullOr types.str;
          default = null;
          example = "23123A800123";
          description = "Installation disk serial number (ID_SERIAL_SHORT as in /dev/disk/by-id)";
        };
        bus = mkOption {
          type = types.enum [
            "nvme"
            "ata"
          ];
          default = "nvme";
          description = "Installation disk bus, prefix of its /dev/disk/by-id/BUS-MODEL_SERIAL name (SCSI/USB names differ: set device)";
        };
        device = mkOption {
          type = types.nullOr types.str;
          default = null;
          example = "/dev/disk/by-id/nvme-WD_BLACK_SN850X_2000GB_23123A800123";
          description = "Exact installation disk path, overrides bus/model/serial (never a /dev/sdX or /dev/nvmeXnY name: the disko script wipes it)";
        };
        espSize = mkOption {
          type = types.str;
          default = "1G";
          description = "EFI System Partition size (Lanzaboote keeps configurationLimit signed UKIs of ~60 MiB each)";
        };
        swapSize = mkOption {
          type = types.strMatching "^[0-9]+[KMGT]$";
          default = "16448M";
          description = "Btrfs swapfile size, at least the RAM size for hibernation";
        };
        partLabelPrefix = mkOption {
          type = types.strMatching "^[A-Za-z0-9_.-]{1,31}$"; # GPT names hold 36 characters, minus "-luks"
          default = config.networking.hostName;
          defaultText = lib.literalExpression "config.networking.hostName";
          example = "disk-main";
          description = ''
            Prefix of the GPT partition names ("<prefix>-esp", "<prefix>-luks") the system boots from (by-partlabel):
            unique per host, so another disko-formatted disk attached (USB enclosure…) is never unlocked or mounted
            instead. "disk-main" keeps the labels of hosts installed before it existed, else relabel them (a switch
            is refused while the labels are missing, with the commands to run)
          '';
        };
      };
      tpm2 = {
        enable = mkOption {
          type = types.bool;
          default = true;
          description = "Unlock the root LUKS2 volume with a TPM2 token enrolled by tpm-reenroll, falling back to passphrase or recovery key (harmless without an enrolled token)";
        };
        pin = mkOption {
          type = types.bool;
          default = true;
          description = "Default of tpm-reenroll: require a PIN with the TPM2 (false: TPM2 only, for headless servers)";
        };
        pcrs = mkOption {
          type = types.str;
          default = "7+15:sha256=0000000000000000000000000000000000000000000000000000000000000000";
          description = "Default PCR policy of tpm-reenroll: Secure Boot state (7) and no volume unlocked yet this boot (15 = 0)";
        };
      };
      execHomeDirs = mkOption {
        type = types.listOf types.str;
        default = [ ];
        description = "Relative directories inside each user's home bind-mounted with exec over noexec /home";
      };
      impermanence = {
        enable = mkOption {
          type = types.bool;
          default = false;
          description = "Enable root (/) impermanence with Btrfs subvolume rollback on boot (keeps /home persistent); opt-in per host";
        };
        persistPath = mkOption {
          type = types.str;
          default = "/persist";
          description = "Mountpoint for the persistent Btrfs subvolume backing opt-in root state";
        };
        oldRootsDays = mkOption {
          type = types.ints.positive;
          default = 30;
          description = "Number of days to keep archived previous root Btrfs subvolumes under old_roots/";
        };
      };
    };
    torrent = {
      interface = mkOption {
        type = types.nullOr (types.strMatching "^[a-zA-Z0-9._-]{1,15}$"); # Linux IFNAMSIZ
        default = null;
        example = "proton0";
        description = "Exact VPN network interface (any provider: `ip link`) qBittorrent binds to across restarts, and the only one torrent-killswitch lets it use (null = any of vpnInterfaces)";
      };
      vpnInterfaces = mkOption {
        type = types.listOf (types.strMatching "^[a-zA-Z0-9._-]+[*]?$");
        default = [
          "proton*"
          "wg0-mullvad"
          "wg-mullvad*"
          "mullvad*"
          "awg*"
          "amn*"
        ];
        example = [
          "proton*"
          "wg-torrent"
        ];
        description = "VPN interface patterns (exact or trailing * prefix for nftables) allowed for outbound Autobrr (and qBittorrent unless interface is set) traffic in torrent-killswitch; a definition replaces this default list";
      };
      dnsServers = mkOption {
        type = types.listOf (types.strMatching "^[0-9a-fA-F:.]+$");
        default = [
          "10.2.0.1"
          "10.8.8.1"
          "10.64.0.1"
        ];
        example = [
          "10.64.0.1"
        ];
        description = "DNS server IPs written to the isolated torrent-stack resolv.conf (routed strictly inside the VPN tunnel; override to a single VPN DNS IP in private config)";
      };
    };
    secrets.sopsFile = mkOption {
      type = types.nullOr types.path;
      default = null;
      example = lib.literalExpression "./secret/secret.yaml";
      description = "SOPS-encrypted secrets file (set by the private flake for real hosts, null on the live ISO): enables sops-nix with the host age key and provisions users' hashedPasswordFile from its `user-password/<name>` keys";
    };
    dns.privateDomains = mkOption {
      type = types.listOf (types.strMatching "^[a-zA-Z0-9.-]+$");
      default = [ ];
      example = [
        "corp.example.com"
        "home.example.net"
      ];
      description = "Additional private/VPN split-DNS domains routed directly to per-link systemd-resolved instead of public DoH";
    };
    dns.upstreams =
      let
        upstreams =
          what:
          mkOption {
            type = types.listOf (types.strMatching "^(https://|tcp-tls:)[^[:space:]]+$"); # Encrypted only
            example = [
              "https://dns.nextdns.io/PROFILE/dns-query"
              "tcp-tls:PROFILE.dns.nextdns.io"
            ];
            description = ''
              Encrypted ${what} DNS upstreams Blocky tries in order before the network's own DNS (Blocky formats:
              https://HOST/PATH for DoH, tcp-tls:HOST for DoT). Defaults to public resolvers (system/default.nix);
              set it in the private flake for a resolver tied to an account (NextDNS, Control D… profile IDs stay out
              of this public repository, though still readable by every local user in the Nix store)
            '';
          };
      in
      {
        filtered = upstreams "filtering (malware, ads…)";
        unfiltered = upstreams "unfiltered, used while `dns-unfiltered` runs,";
      };
    trusted-networks = {
      uuids = mkOption {
        type = types.listOf (
          types.strMatching "^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$"
        );
        default = [ ];
        example = [ "550e8400-e29b-41d4-a716-446655440000" ];
        description = "Trusted NetworkManager connection UUIDs (dynamically allow LAN sharing ports and start Syncthing)";
      };
      subnets = mkOption {
        type = types.listOf (types.strMatching "^[0-9a-fA-F:.]+/[0-9]{1,3}$");
        default = [ ];
        example = [ "fd00::/8" ];
        description = "Optional trusted IPv4/IPv6 CIDR subnets allowed to reach local LAN sharing ports (prefer uuids/interfaces over RFC1918 subnets)";
      };
      interfaces = mkOption {
        type = types.listOf (types.strMatching "^[a-zA-Z0-9._-]+[*]?$");
        default = [ ];
        example = [
          "wg0"
          "tailscale0"
        ];
        description = "Trusted virtual/VPN network interface patterns allowed to reach local LAN sharing ports and Syncthing (avoid wildcard physical NICs like enp*)";
      };
    };
  };
}
