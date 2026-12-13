{ config, lib, ... }:
let
  sshPorts = lib.concatMapStringsSep ", " toString config.services.openssh.ports;
  lanPortsTcp = if config.services.samba.enable then "{ 445, 22000 }" else "{ 22000 }"; # SMB3 (when enabled), Syncthing sync
  lanPortsUdp = "{ 21027, 22000 }"; # Syncthing local discovery & QUIC sync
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

    # Servers stay on trusted networks: open Syncthing (and SMB3 when enabled) to LAN without NetworkManager gating
    firewall.extraInputRules = ''
      ip saddr { 10.0.0.0/8, 172.16.0.0/12, 192.168.0.0/16 } tcp dport ${lanPortsTcp} accept
      ip saddr { 10.0.0.0/8, 172.16.0.0/12, 192.168.0.0/16 } udp dport ${lanPortsUdp} accept
      ip6 saddr { fc00::/7, fe80::/10 } tcp dport ${lanPortsTcp} accept
      ip6 saddr { fc00::/7, fe80::/10 } udp dport ${lanPortsUdp} accept
    '';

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

  # Cross-build ARM images on servers too
  boot = {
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
