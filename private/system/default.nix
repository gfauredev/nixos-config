# Example private system configuration
_: {
  # Networks trusted for LAN sharing (Syncthing, LocalSend firewall rules + Syncthing gating)
  # List NetworkManager connection UUIDs with: nmcli -f NAME,UUID,TYPE con show
  # trusted-networks = {
  #   uuids = [ "550e8400-e29b-41d4-a716-446655440000" ];
  #   interfaces = [ "wg0" ];
  # };
  # Additional private/VPN split-DNS domains routed directly to per-link systemd-resolved
  # dns.privateDomains = [ "corp.example.com" ];
}
