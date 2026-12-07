{
  config,
  pkgs-unstable,
  ...
}: # VPN GUI & CLI clients
let
  inherit (config.lib.sandbox) mkMinimalGui;

  tor-browser-sandboxed = mkMinimalGui (
    { sloth, ... }:
    {
      app.package = pkgs-unstable.tor-browser;
      flatpak.appId = "org.torproject.torbrowser";
      bubblewrap = {
        bind.rw = [
          (sloth.mkdir (sloth.concat' sloth.xdgDataHome "/tor-browser"))
        ];
        env.MOZ_ENABLE_WAYLAND = "1";
      };
    }
  );
in
{
  home.packages = with pkgs-unstable; [
    # VPN clients talk to host system D-Bus (NetworkManager / mullvad-daemon) to manage tunnels
    mullvad-vpn # Anonymous VPN service (GUI)
    proton-vpn # Swiss VPN service (Python GUI)
    proton-vpn-cli # Swiss VPN service (CLI)
    tor # Onion router
    tor-browser-sandboxed # Sandboxed Onion browser
    # i2p # Invisible web browser
    # nym # Super-anonymous routing protocol FIXME lacks desktop apps
  ];
}
