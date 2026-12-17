# Example private system configuration
_: {
  # Disk wiped & partitioned by the host's disko script (see README _2._), per host, from `lsblk -do NAME,MODEL,SERIAL,TRAN`
  # (needs `{ config, ... }:` above instead of `_:`; set filesystem.disk.device = "/dev/disk/by-id/…" for USB/SCSI disks)
  # filesystem.disk =
  #   {
  #     chimera = { model = "WD_BLACK SN850X 2000GB"; serial = "23123A800123"; };
  #     cerberus = { bus = "ata"; model = "Samsung SSD 870 EVO 4TB"; serial = "S6BCNX0T000000A"; };
  #   }
  #   .${config.networking.hostName} or { };

  # Public key of the offline binary cache signed by nix-cache-export (see README _0._), trusted by hosts & live ISO
  # offlineCache.publicKeys = [ "offline-cache-1:…" ];

  # Networks trusted for LAN sharing (Syncthing & SMB3 firewall rules + Syncthing gating)
  # List NetworkManager connection UUIDs with: nmcli -f NAME,UUID,TYPE con show
  # trusted-networks = {
  #   uuids = [ "550e8400-e29b-41d4-a716-446655440000" ];
  #   interfaces = [ "wg0" ];
  # };

  # Wi-Fi with an encrypted PSK: add `wifi.home: <psk>` with `sops secret/secret.yaml`. sops-nix renders it into a
  # root-only env file on /run (tmpfs), NetworkManager-ensure-profiles substitutes it into the profile it writes to
  # /run/NetworkManager/system-connections (tmpfs, 0600). The PSK is system-owned (psk-flags 0), so NetworkManager
  # never asks a secret agent for it: an agent-owned PSK (psk-flags 1 + ensureProfiles.secrets / nm-file-secret-agent)
  # is requested on every activation and the session's own agent (nmcli --ask, Vicinae, applets…) is asked first,
  # so it prompts for the password at every connection. mkIf: the live ISO sets no secrets.sopsFile
  # (needs `{ config, lib, ... }:` above instead of `_:`)
  # sops = lib.mkIf (config.secrets.sopsFile != null) {
  #   secrets."wifi/home" = { };
  #   templates."nm-wifi.env" = {
  #     # Single quotes keep the PSK verbatim in the systemd EnvironmentFile (unless it contains a single quote)
  #     content = "HOME_WIFI_PSK='${config.sops.placeholder."wifi/home"}'";
  #     restartUnits = [ "NetworkManager-ensure-profiles.service" ];
  #   };
  # };
  # networking.networkmanager.ensureProfiles = lib.mkIf (config.secrets.sopsFile != null) {
  #   environmentFiles = [ config.sops.templates."nm-wifi.env".path ];
  #   profiles.home-wifi = {
  #     connection = { id = "home-wifi"; type = "wifi"; };
  #     wifi.ssid = "Home Wi-Fi";
  #     wifi-security = { key-mgmt = "wpa-psk"; psk = "$HOME_WIFI_PSK"; }; # envsubst at service start
  #   };
  # };

  # Additional private/VPN split-DNS domains routed directly to per-link systemd-resolved
  # dns.privateDomains = [ "corp.example.com" ];

  # Pin qBittorrent strictly to a single VPN interface of any provider (name from `ip link` while connected;
  # bound on every start, and the only interface the killswitch lets it use) and use that provider's DNS
  # to avoid multi-provider resolver fallback stalls. Autobrr keeps vpnInterfaces: set it to restrict it too
  # torrent = {
  #   interface = "proton0"; # Proton VPN app (WireGuard), or "wg0-mullvad", a NetworkManager WireGuard name…
  #   dnsServers = [ "10.2.0.1" ]; # Proton VPN DNS (10.64.0.1 Mullvad, else the provider's in-tunnel DNS)
  #   vpnInterfaces = [ "proton*" ]; # Replaces the default list (exact names or trailing * prefixes)
  # };
  # services.qbittorrent.serverConfig = {
  #   Preferences.WebUI = {
  #     Username = "admin";
  #     # Required for a stable login (and for autobrr): NixOS rewrites qBittorrent.conf from serverConfig on
  #     # every start, so a password set in the WebUI is lost, and without one qBittorrent prints a new
  #     # temporary password to the journal each start. Generate with `qbittorrent_password` (the hash lands
  #     # in the world-readable Nix store: use a strong, unique password)
  #     Password_PBKDF2 = "@ByteArray(...)";
  #   };
  #   BitTorrent.Session = {
  #     DefaultSavePath = "/srv/torrents/complete";
  #     TempPathEnabled = true;
  #     TempPath = "/srv/torrents/incomplete";
  #   };
  # };

  # Hardened SMB3-only file sharing (TCP/445 opens automatically on trusted-networks on PCs and on LAN on servers;
  # create Samba user password once with `sudo smbpasswd -a <user>`)
  # Mount from a Linux client with:
  #   gio mount smb://server/share   (unprivileged, mounted under $XDG_RUNTIME_DIR/gvfs/)
  #   sudo mount -t cifs //server/share /mnt/share -o vers=3.1.1,seal,username=<user>,uid=$(id -u),gid=$(id -g)
  # services.samba = {
  #   enable = true;
  #   settings.share = {
  #     path = "/srv/share";
  #     browseable = "yes";
  #     "read only" = "no";
  #     "valid users" = "gf";
  #     "create mask" = "0640";
  #     "directory mask" = "0750";
  #   };
  # };

  # Headless server remote LUKS unlock (setting authorizedKeys auto-enables initrd SSH on port 2222)
  # and SMART failure email notifications (configure an MTA / msmtp alongside)
  # boot.initrd = {
  #   availableKernelModules = [ "igc" ]; # Add server NIC driver
  #   network.ssh = {
  #     authorizedKeys = [ "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAA..." ];
  #     hostKeys = [ "/etc/secrets/initrd/ssh_host_ed25519_key" ];
  #   };
  # };
  # services.smartd.notifications.mail = {
  #   enable = true;
  #   recipient = "me@mydoma.in";
  # };
}
