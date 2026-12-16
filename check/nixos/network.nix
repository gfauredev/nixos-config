{
  lib,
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
)
