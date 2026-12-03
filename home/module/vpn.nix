{ pkgs-unstable, ... }: # VPN GUI & CLI clients
{
  home.packages = with pkgs-unstable; [
    mullvad-vpn # Anonymous VPN service (GUI)
    proton-vpn # Swiss VPN service (Python GUI)
    proton-vpn-cli # Swiss VPN service (CLI)
    tor # Onion router
    tor-browser # Onion browser TODO sandbox
    # i2p # Invisible web browser
    # nym # Super-anonymous routing protocol FIXME lacks desktop apps
  ];
}
