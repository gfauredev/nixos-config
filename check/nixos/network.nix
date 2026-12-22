{
  lib,
  hostName,
  c,
  check,
  isLive,
  ...
}: # Name resolution, firewall, LAN file sharing and time synchronisation
check (
  (c.services.resolved.settings.Resolve.LLMNR or true) == false
) "systemd-resolved LLMNR must be disabled"
++ check (
  (c.services.resolved.settings.Resolve.MulticastDNS or true) == false
) "systemd-resolved MulticastDNS must be disabled"
++ lib.optionals (!isLive) (
  check c.networking.firewall.enable "networking.firewall must be enabled"
  ++ check (
    c.networking.firewall.checkReversePath == "loose"
  ) "networking.firewall.checkReversePath must be loose for WireGuard/VPN compatibility"
  ++ check (lib.hasInfix "wg*" c.networking.firewall.extraReversePathFilterRules) "networking.firewall.extraReversePathFilterRules must allow VPN tunnel interfaces"
  ++ lib.optionals (c.services.nym-vpnd.enable or false) (
    check (lib.hasInfix "nym*" c.networking.firewall.extraReversePathFilterRules) "firewall extraReversePathFilterRules must allow nym* tunnel interfaces"
  )
  ++ check (
    c.environment.etc ? "request-key.conf"
  ) "environment.etc.\"request-key.conf\" must configure CIFS kernel upcalls"
  ++ lib.optionals c.services.avahi.enable (
    check (!c.services.avahi.openFirewall) "services.avahi.openFirewall must be false"
  )
  ++ lib.optionals c.services.samba.enable (
    check (!c.services.samba.openFirewall) "services.samba.openFirewall must be false"
    ++ check (!c.services.samba.nmbd.enable) "services.samba.nmbd must be disabled"
    ++ check (
      (c.services.samba.settings.global."server min protocol" or "") == "SMB3"
    ) "Samba server min protocol must be SMB3"
    ++ check (
      (c.services.samba.settings.global."smb encrypt" or "") == "required"
    ) "Samba smb encrypt must be required"
    ++ lib.optionals c.isServer (
      check (lib.hasInfix "445" c.networking.firewall.extraInputRules) "Server with Samba enabled must allow TCP/445 on LAN in extraInputRules"
    )
  )
  ++ lib.optionals c.isServer (
    check (
      lib.hasInfix "iifname !=" c.networking.firewall.extraInputRules
      && lib.hasInfix ''"virbr*"'' c.networking.firewall.extraInputRules
      && lib.hasInfix ''"podman*"'' c.networking.firewall.extraInputRules
      && lib.hasInfix ''"wg*"'' c.networking.firewall.extraInputRules
    ) "Server LAN firewall extraInputRules must exclude VPN, VM, and container interfaces"
  )
  ++ lib.optionals c.services.chrony.enable (
    check c.services.chrony.enableNTS "chrony must authenticate time with NTS (services.chrony.enableNTS)"
  )
  ++ (
    let
      inherit (c.networking.networkmanager.ensureProfiles) profiles;
      profileList = lib.attrValues profiles;
    in
    lib.optionals (profiles != { }) (
      check (
        lib.all (p: !(p ? trusted) && !(p ? secret)) profileList
      ) "ensureProfiles must strip trusted and secret before INI generation"
      ++ check (
        lib.all (p: !(p ? ipv4) || p.ipv4 ? method) profileList
        && lib.all (p: !(p ? ipv6) || p.ipv6 ? method) profileList
      ) "ensureProfiles with [ipv4]/[ipv6] must set method"
      ++ lib.optionals (hostName == "griffin-impermanence" && profiles ? home-wifi) (
        check (
          profiles.home-wifi.connection ? uuid
          && builtins.elem profiles.home-wifi.connection.uuid c.trusted-networks.uuids
        ) "trusted ensureProfiles entry must add its UUID to trusted-networks.uuids"
        ++ check (
          (profiles.home-wifi.ipv4.method or "") == "auto"
          && (profiles.home-wifi.ipv4.dhcp-send-hostname or false) == true
          && (profiles.home-wifi.ipv6.method or "") == "auto"
          && (profiles.home-wifi.ipv6.dhcp-send-hostname or false) == true
        ) "trusted LAN ensureProfiles entry must set auto IP method and DHCP hostname"
        ++ check (
          (profiles.home-wifi.wifi.mode or "") == "infrastructure"
        ) "Wi-Fi ensureProfiles entry must default wifi.mode to infrastructure"
        ++ check (
          c.sops.secrets ? "wifi/Home Wi-Fi"
          && builtins.elem "NetworkManager-ensure-profiles.service" (
            c.sops.secrets."wifi/Home Wi-Fi".restartUnits or [ ]
          )
          && profiles.home-wifi.wifi-security ? psk
          && (profiles.home-wifi.wifi-security.psk-flags or null) == 0
        ) "ensureProfiles secret = wifi must declare sops.secrets and inject system psk"
        ++ lib.optionals (profiles ? edunet) (
          check (
            !(profiles.edunet ? ipv4) && !(profiles.edunet ? ipv6)
          ) "untrusted ensureProfiles entry must not emit [ipv4]/[ipv6] hostname overrides"
          ++ check (
            c.sops.secrets ? "802-1x/eduroam"
            && profiles.edunet."802-1x" ? password
            && (profiles.edunet."802-1x".password-flags or null) == 0
          ) "ensureProfiles secret = 802-1x must declare sops.secrets and inject password"
        )
      )
    )
  )
)
