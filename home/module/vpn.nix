{
  config,
  pkgs-unstable,
  ...
}: # VPN GUI & CLI clients
let
  inherit (config.lib.sandbox) mkIsolatedMinimalGui;

  tor-browser-sandboxed = mkIsolatedMinimalGui (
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
    # VPN clients talk to host system D-Bus (NetworkManager) to manage tunnels;
    # Mullvad CLI + daemon are enabled system-wide via services.mullvad-vpn (pkgs.mullvad)
    proton-vpn # Swiss VPN service (Python GUI)
    proton-vpn-cli # Swiss VPN service (CLI)
    tor # Onion router
    tor-browser-sandboxed # Sandboxed Onion browser (pasta + nftables network isolation)
    # i2p # Invisible web browser
    # nym # Super-anonymous routing protocol FIXME lacks desktop apps
  ];
}
