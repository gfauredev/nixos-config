{
  config,
  pkgs-unstable,
  ...
}: # VPN GUI & CLI clients
let
  inherit (config.lib.sandbox) mkGui;

  tor-browser-sandboxed = mkGui (
    { sloth, ... }:
    {
      app.package = pkgs-unstable.tor-browser;
      flatpak.appId = "org.torproject.torbrowser";
      bubblewrap = {
        sockets.pipewire = true;
        bind.rw = [
          (sloth.mkdir (sloth.concat' sloth.homeDir "/.tor project"))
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
