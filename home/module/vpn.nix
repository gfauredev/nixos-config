{
  config,
  pkgs,
  pkgs-unstable,
  ...
}: # VPN GUI & CLI clients
let
  inherit (config.lib.sandbox) mkIsolatedMinimalGui;

  nym-vpn-app = pkgs.callPackage ../../package/nym-vpn-app.nix { };
  nym-wallet = pkgs.callPackage ../../package/nym-wallet.nix { };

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
    # VPN clients talk to host system D-Bus (NetworkManager) / nym-vpnd socket to manage tunnels
    nym-vpn-app # Nym mixnet / multi-hop AmneziaWG desktop VPN client
    nym-wallet # Nym desktop wallet (tokens, delegation, mixnode bonding)
    proton-vpn # Swiss VPN service (Python GUI)
    proton-vpn-cli # Swiss VPN service (CLI)
    tor # Onion router
    tor-browser-sandboxed # Sandboxed Onion browser (pasta + nftables network isolation)
  ];

  xdg.mimeApps.defaultApplications = {
    "x-scheme-handler/nymvpn" = "NymVPN.desktop";
    "x-scheme-handler/nym-vpn" = "NymVPN.desktop";
  };
}
