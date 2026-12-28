{ config, lib, ... }:
let
  sshPorts = lib.concatMapStringsSep ", " toString config.services.openssh.ports;
  lanPortsTcp = if config.services.samba.enable then "{ 445, 22000 }" else "{ 22000 }"; # SMB3 (when enabled), Syncthing sync
  lanPortsUdp = "{ 21027, 22000 }"; # Syncthing local discovery & QUIC sync
  # Exclude commercial VPN tunnels, libvirt VMs and container bridges from RFC1918/ULA LAN allow rules;
  # personal mesh VPNs (e.g. wg0, tailscale0) can opt in explicitly via trusted-networks.interfaces
  untrustedLanIfaces = lib.unique (
    [
      "wg*"
      "awg*"
      "amn*"
      "nym*"
      "proton*"
      "mullvad*"
      "tun*"
      "tap*"
      "virbr*"
      "podman*"
      "cni-*"
      "docker*"
    ]
    ++ config.torrent.vpnInterfaces
    ++ lib.optional (config.torrent.interface != null) config.torrent.interface
  );
  untrustedIfacesSet = "{ ${lib.concatMapStringsSep ", " (i: ''"${i}"'') untrustedLanIfaces} }";
in
{
  imports = [ ./machine.nix ];

  isServer = lib.mkDefault true;
  # Unattended reboots: TPM2 only (no PIN), the initrd SSH unlock below stays the fallback when the TPM refuses
  filesystem.tpm2.pin = lib.mkDefault false;

  networking = {
    networkmanager.enable = lib.mkOverride 900 false; # Prefer systemd-networkd with stable MAC on servers
    useNetworkd = lib.mkDefault true;
    useDHCP = lib.mkDefault true;

    # Servers stay on trusted LANs: open Syncthing (and SMB3 when enabled) to LAN, excluding VPN/VM/container interfaces
    firewall.extraInputRules = lib.concatStringsSep "\n" (
      [
        "iifname != ${untrustedIfacesSet} ip saddr { 10.0.0.0/8, 172.16.0.0/12, 192.168.0.0/16 } tcp dport ${lanPortsTcp} accept"
        "iifname != ${untrustedIfacesSet} ip saddr { 10.0.0.0/8, 172.16.0.0/12, 192.168.0.0/16 } udp dport ${lanPortsUdp} accept"
        "iifname != ${untrustedIfacesSet} ip6 saddr { fc00::/7, fe80::/10 } tcp dport ${lanPortsTcp} accept"
        "iifname != ${untrustedIfacesSet} ip6 saddr { fc00::/7, fe80::/10 } udp dport ${lanPortsUdp} accept"
      ]
      ++ lib.concatMap (iface: [
        ''iifname "${iface}" tcp dport ${lanPortsTcp} accept''
        ''iifname "${iface}" udp dport ${lanPortsUdp} accept''
      ]) config.trusted-networks.interfaces
    );

    # Native nftables rate-limiting for new SSH connections (replaces root Python fail2ban daemon)
    nftables.tables.ssh-ratelimit = lib.mkIf config.services.openssh.enable {
      family = "inet";
      content = ''
        set ssh-v4 {
          type ipv4_addr
          size 65536
          flags dynamic, timeout
          timeout 1m
        }
        set ssh-v6 {
          type ipv6_addr
          size 65536
          flags dynamic, timeout
          timeout 1m
        }
        chain input {
          type filter hook input priority filter - 1; policy accept;
          ct state new tcp dport { ${sshPorts} } ip saddr != 127.0.0.1 update @ssh-v4 { ip saddr limit rate over 4/minute burst 6 packets } drop
          ct state new tcp dport { ${sshPorts} } ip6 saddr != ::1 update @ssh-v6 { ip6 saddr and ffff:ffff:ffff:ffff:: limit rate over 4/minute burst 6 packets } drop
        }
      '';
    };
  };

  # Nobody is there to restart a frozen server: the hardware watchdog resets it when systemd stops answering
  systemd.settings.Manager.RuntimeWatchdogSec = lib.mkDefault "30s";

  boot = {
    kernel.sysctl."kernel.panic" = lib.mkDefault 10; # Reboot 10 s after a kernel panic instead of halting
    # Cross-build ARM images on servers too
    binfmt.emulatedSystems = [ "aarch64-linux" ];
    # Enable remote SSH LUKS unlock in initrd automatically whenever authorizedKeys/Files are set in private config
    initrd.network =
      let
        hasInitrdSshKeys =
          config.boot.initrd.network.ssh.authorizedKeys != [ ]
          || config.boot.initrd.network.ssh.authorizedKeyFiles != [ ];
      in
      {
        enable = lib.mkDefault hasInitrdSshKeys;
        ssh = {
          enable = lib.mkDefault hasInitrdSshKeys;
          port = lib.mkDefault 2222;
          ignoreEmptyHostKeys = lib.mkDefault false;
        };
      };
  };

  services = {
    nfs.server.enable = lib.mkDefault false;
    # Notify active SSH terminals on SMART failures; configure services.smartd.notifications.mail in private config for remote alerts
    smartd.notifications.wall.enable = lib.mkDefault true;
    openssh = {
      enable = lib.mkDefault false; # Do not enable the OpenSSH daemon by default
      settings = {
        PermitRootLogin = lib.mkDefault "no";
        PasswordAuthentication = lib.mkDefault false;
        KbdInteractiveAuthentication = lib.mkDefault false;
        PermitEmptyPasswords = lib.mkDefault false;
        X11Forwarding = lib.mkDefault false;
        AllowAgentForwarding = lib.mkDefault false;
        LogLevel = "VERBOSE";
      };
    };
  };
}
