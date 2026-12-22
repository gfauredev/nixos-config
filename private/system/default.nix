# Example private system configuration (not imported by the public flake; imported by private/flake.nix)
{ config, lib, ... }:
let
  # Disk wiped & partitioned by the host's disko script (see README _2._), per host, from `lsblk -do NAME,MODEL,SERIAL,TRAN`
  # (set filesystem.disk.device = "/dev/disk/by-id/…" for USB/SCSI disks)
  disks = {
    chimera = {
      model = "WD_BLACK SN850X 2000GB";
      serial = "23123A800123";
    };
    cerberus = {
      bus = "ata";
      model = "Samsung SSD 870 EVO 4TB";
      serial = "S6BCNX0T000000A";
    };
  };
in
{
  filesystem.disk = disks.${config.networking.hostName} or { };

  # Networks trusted for LAN sharing (Syncthing & SMB3 firewall rules + Syncthing gating)
  # Prefer `trusted = true;` on declarative `ensureProfiles` profiles below; use `uuids` for imperative NM
  # connections (`nmcli -f NAME,UUID,TYPE con show`) and `interfaces` only for non-NM trusted tunnels
  trusted-networks = {
    uuids = [ "550e8400-e29b-41d4-a716-446655440000" ];
    # interfaces = [ "tailscale0" ]; # Non-NM trusted mesh tunnels only (avoid commercial VPNs like wg0)
  };

  # Network secrets: add them with `sops secret/secret.yaml` and set `secret = "wifi"` or `secret = "802-1x"`
  # on the ensureProfiles profile (system/module/sops.nix auto-declares `sops.secrets."<kind>/<connection.id>"`
  # and injects it as a system-owned secret, so NetworkManager never prompts for it; never set psk/password here):
  # - `secret = "wifi"` (YAML `wifi: { "Home Wi-Fi": <psk> }`): wifi-security.psk, key-mgmt defaults to wpa-psk
  # - `secret = "802-1x"` (YAML `802-1x: { eduroam: <password> }`): 802-1x.password (WPA-Enterprise or wired 802.1X),
  #   Wi-Fi key-mgmt defaults to wpa-eap; eap, identity, phase2-auth, ca-cert… stay in the profile
  # Guarded on secrets.sopsFile != null because the live ISO sets no secrets.sopsFile
  networking.networkmanager.ensureProfiles.profiles = lib.mkIf (config.secrets.sopsFile != null) {
    home-wifi = {
      trusted = true; # Auto-assigns a stable UUID (or reuses connection.uuid) and adds it to trusted-networks.uuids
      secret = "wifi"; # Auto-declares sops.secrets."wifi/Home Wi-Fi" and injects wifi-security.psk
      connection = {
        id = "Home Wi-Fi";
        type = "wifi";
      };
      wifi.ssid = "Home Wi-Fi";
    };
    eduroam = {
      secret = "802-1x"; # Auto-declares sops.secrets."802-1x/eduroam" and injects 802-1x.password
      connection = {
        id = "eduroam";
        type = "wifi";
      };
      wifi.ssid = "eduroam";
      "802-1x" = {
        eap = "ttls";
        identity = "user@example.edu";
        anonymous-identity = "anonymous@example.edu";
        phase2-auth = "pap";
        # ca-cert = "${./eduroam-ca.pem}"; # Add your institution's CA bundle next to this file
        domain-suffix-match = "example.edu";
      };
    };
  };

  # Additional private/VPN split-DNS domains routed directly to per-link systemd-resolved
  dns.privateDomains = [ "corp.example.com" ];

  # Encrypted DNS tied to an account (NextDNS, Control D…), tried in order before the network's DNS; its profile ID
  # stays out of the public repository (still readable by local users in the Nix store). `dns-unfiltered [MINUTES]`
  # switches to dns.upstreams.unfiltered (public unfiltered resolvers by default) for a while
  dns.upstreams.filtered = [
    "https://dns.nextdns.io/PROFILE/dns-query" # DoH (port 443)
    "tcp-tls:PROFILE.dns.nextdns.io" # DoT (port 853), harder to block together with DoH
    "https://protective.joindns4.eu/dns-query" # Another provider when NextDNS is down
  ];

  # Pin qBittorrent strictly to a single VPN interface of any provider (name from `ip link` while connected;
  # bound on every start, and the only interface the killswitch lets it use) and use that provider's DNS
  # to avoid multi-provider resolver fallback stalls. Autobrr keeps vpnInterfaces: set it to restrict it too
  torrent = {
    interface = "proton0"; # Proton VPN app (WireGuard), or "wg0-mullvad", a NetworkManager WireGuard name…
    dnsServers = [ "10.2.0.1" ]; # Proton VPN DNS (10.64.0.1 Mullvad, else the provider's in-tunnel DNS)
    vpnInterfaces = [ "proton*" ]; # Replaces the default list (exact names or trailing * prefixes)
  };
  services = {
    qbittorrent.serverConfig = {
      Preferences.WebUI = {
        Username = "admin";
        # Required for a stable login (and for autobrr): NixOS rewrites qBittorrent.conf from serverConfig on
        # every start, so a password set in the WebUI is lost, and without one qBittorrent prints a new
        # temporary password to the journal each start. Generate with `qbittorrent_password` (the hash lands
        # in the world-readable Nix store: use a strong, unique password)
        Password_PBKDF2 = "@ByteArray(...)";
      };
    };

    # Hardened SMB3-only file sharing (TCP/445 opens automatically on trusted-networks on PCs and on LAN on servers;
    # create Samba user password once with `sudo smbpasswd -a <user>`)
    # Mount from a Linux client with:
    #   gio mount smb://server/share   (unprivileged, mounted under $XDG_RUNTIME_DIR/gvfs/)
    #   sudo mount -t cifs //server/share /mnt/share -o vers=3.1.1,seal,username=<user>,uid=$(id -u),gid=$(id -g)
    samba = lib.mkIf config.isServer {
      enable = true;
      settings.share = {
        path = "/srv/share";
        browseable = "yes";
        "read only" = "no";
        "valid users" = "gf";
        "create mask" = "0640";
        "directory mask" = "0750";
      };
    };

    # SMART failure email notifications on servers (configure an MTA / msmtp alongside)
    smartd.notifications.mail = lib.mkIf config.isServer {
      enable = true;
      recipient = "me@mydoma.in";
    };
  };

  # Headless server remote LUKS unlock (setting authorizedKeys auto-enables initrd SSH on port 2222)
  boot.initrd = lib.mkIf config.isServer {
    availableKernelModules = [ "igc" ]; # Add server NIC driver
    network.ssh = {
      authorizedKeys = [ "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAA..." ];
      hostKeys = [ "/etc/secrets/initrd/ssh_host_ed25519_key" ];
    };
  };
}
