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
in
{
  options.services.nym-vpnd = {
    enable = lib.mkEnableOption "NymVPN background daemon (nym-vpnd) and CLI tools";
  };

  config = lib.mkIf cfg.enable {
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
      wantedBy = [ "multi-user.target" ];
      before = [ "network-online.target" ];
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
      startLimitBurst = 6;
      startLimitIntervalSec = 24;
      serviceConfig = {
        ExecStart = "${nym-vpn-core}/bin/nym-vpnd -v run-as-service";
        Restart = "on-failure";
        RestartSec = 2;
        LimitCORE = 0;
        StateDirectory = "nym-vpnd";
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
        ProtectHome = true;
        PrivateTmp = true;
      };
    };
  };
}
