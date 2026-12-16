{
  config,
  lib,
  pkgs,
  ...
}: # NymVPN system daemon (nym-vpnd), CLI (nym-vpnc), and Polkit integration
let
  cfg = config.services.nym-vpnd;
  nym-vpn-core = pkgs.callPackage ../../package/nym-vpn-core.nix { };
  polkitPolicy = pkgs.writeTextFile {
    name = "nym-vpnd-polkit-policy";
    destination = "/share/polkit-1/actions/com.nymvpn.vpnd.policy";
    text = ''
      <?xml version="1.0" encoding="UTF-8"?>
      <!DOCTYPE policyconfig PUBLIC
        "-//freedesktop//DTD PolicyKit Policy Configuration 1.0//EN"
        "http://www.freedesktop.org/standards/PolicyKit/1/policyconfig.dtd">
      <policyconfig>
        <vendor>NymVPN</vendor>
        <vendor_url>https://nym.com</vendor_url>
        <action id="com.nymvpn.vpnd.unix-access">
          <description>Access NymVPN daemon</description>
          <message>Authentication is required to access the NymVPN daemon</message>
          <defaults>
            <allow_any>auth_admin</allow_any>
            <allow_inactive>auth_admin</allow_inactive>
            <allow_active>auth_self</allow_active>
          </defaults>
        </action>
      </policyconfig>
    '';
  };
  mkOnDemandService = import ../lib/on-demand.nix { inherit lib pkgs; };
in
{
  options.services.nym-vpnd = {
    enable = lib.mkEnableOption "NymVPN background daemon (nym-vpnd) and CLI tools";
    onDemand = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = "Start nym-vpnd only on demand (`nym on|off|status`, or launching the NymVPN app) instead of at boot";
    };
  };

  config = lib.mkIf cfg.enable (
    lib.mkMerge [
      {
        users.groups.nym-vpn = { };

        environment.systemPackages = [
          nym-vpn-core
          polkitPolicy
        ];

        security.polkit.extraConfig = ''
          polkit.addRule(function(action, subject) {
            if (action.id == "com.nymvpn.vpnd.unix-access" &&
                subject.active && subject.local &&
                (subject.isInGroup("wheel") || subject.isInGroup("wg") || subject.isInGroup("nym-vpn"))) {
              return polkit.Result.YES;
            }
          });
        '';

        systemd.services.nym-vpnd = {
          description = "NymVPN daemon";
          wantedBy = [ "multi-user.target" ]; # Cleared by mkOnDemandService when onDemand
          wants = [ "systemd-resolved.service" ];
          after = [
            "NetworkManager.service"
            "systemd-resolved.service"
          ];
          path = [
            pkgs.coreutils
            pkgs.iproute2
            pkgs.iptables
            pkgs.nftables
          ];
          # Set the tunnel's DNS per link through systemd-resolved over D-Bus (Blocky sends private/VPN
          # domains and its fallback there), never by rewriting /etc/resolv.conf (a read-only store symlink here)
          environment.NYM_DNS_MODULE = "systemd";
          startLimitBurst = 6;
          startLimitIntervalSec = 24;
          serviceConfig = {
            ExecStart = "${nym-vpn-core}/bin/nym-vpnd -v run-as-service";
            Restart = "on-failure";
            RestartSec = 2;
            LimitCORE = 0;
            StateDirectory = "nym-vpnd";
            LogsDirectory = "nym-vpnd";
            ConfigurationDirectory = "nym";
            AmbientCapabilities = [
              "CAP_NET_ADMIN"
              "CAP_NET_RAW"
              "CAP_NET_BIND_SERVICE"
            ];
            CapabilityBoundingSet = [
              "CAP_NET_ADMIN"
              "CAP_NET_RAW"
              "CAP_NET_BIND_SERVICE"
            ];
            # nym-dns only accepts systemd-resolved when /etc/resolv.conf matches resolved's stub file
            BindReadOnlyPaths = [ "/run/systemd/resolve/stub-resolv.conf:/etc/resolv.conf" ];

            # Hardening: the daemon runs as root (DAC owner of most secrets) and is network-facing prebuilt code.
            # ProtectSystem "strict" locks down /var/lib/* (including exec-mounted /var/lib/flatpak); /run stays
            # writable for its fixed /run/nym-vpn.sock socket while more-specific InaccessiblePaths hide /run/secrets*
            ProtectSystem = "strict";
            ReadWritePaths = [
              "/etc/nym" # ConfigurationDirectory: network discovery cache, global config
              "/run" # Fixed /run/nym-vpn.sock client socket
            ];
            ProtectHome = true;
            PrivateTmp = true;
            InaccessiblePaths = [
              "-/boot" # ESP: signed boot images
              "-/persist" # Impermanence state (host age key, Secure Boot keys…)
              "-/var/lib/sbctl" # Secure Boot signing keys
              "-/var/lib/sops-nix" # Host age key
              "-/run/secrets"
              "-/run/secrets.d"
              "-/run/secrets-for-users"
              "-/etc/nix/netrc" # Private registry / binary cache credentials
              "-/etc/secrets"
              "-/etc/shadow"
              "-/etc/ssh"
              "-/etc/NetworkManager/system-connections" # Wi-Fi/VPN credentials
              "-/var/lib/NetworkManager"
              "-/var/lib/private" # DynamicUser service state
              "-/var/lib/caddy" # Local CA private key
              "-/var/lib/bluetooth" # Pairing keys
              "-/var/lib/fprint" # Fingerprint templates
              "-/var/lib/flatpak" # Exec-mounted system Flatpaks
              "-/var/lib/libvirt" # VM images and config
              "-/var/lib/samba" # SMB credential DB
              "-/var/lib/qBittorrent"
              "-/var/lib/autobrr"
              "-/var/lib/systemd/credential.secret"
            ];
            NoNewPrivileges = true;
            RestrictSUIDSGID = true;
            LockPersonality = true;
            MemoryDenyWriteExecute = true;
            RestrictRealtime = true;
            RestrictNamespaces = true;
            ProtectClock = true;
            ProtectHostname = true;
            ProtectKernelLogs = true;
            ProtectKernelModules = true;
            # Read-only cgroupfs: a root process could otherwise move itself out of its unit cgroup and
            # escape device/IP restrictions (cost: nym-exclude split tunnelling reports itself unavailable)
            ProtectControlGroups = true;
            # ProtectKernelTunables stays off: it sets src_valid_mark / disable_ipv6 sysctls
            DevicePolicy = "closed";
            DeviceAllow = [ "/dev/net/tun rw" ];
            RestrictAddressFamilies = [
              "AF_UNIX" # Client socket, D-Bus (polkit, resolved, NetworkManager)
              "AF_INET"
              "AF_INET6"
              "AF_NETLINK" # Routes, links, nftables kill switch
            ];
            SystemCallArchitectures = "native";
            SystemCallFilter = [
              "~@clock"
              "~@cpu-emulation"
              "~@debug"
              "~@module"
              "~@mount"
              "~@obsolete"
              "~@raw-io"
              "~@reboot"
              "~@swap"
            ];
          };
        };
      }
      (mkOnDemandService {
        name = "nym";
        units = [ "nym-vpnd.service" ];
        description = "Run NymVPN daemon until logout";
        inherit (cfg) onDemand;
      })
    ]
  );
}
