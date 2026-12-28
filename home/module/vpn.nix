{
  config,
  pkgs,
  pkgs-unstable,
  ...
}: # VPN GUI & CLI clients
let
  inherit (config.lib.sandbox) mkMinimalGui;

  # Launching the app starts the on-demand daemon (system/module/nym.nix: `nym on`); no-op where it runs at boot
  # (shell wrapper in front of the binary GApps one, which has no --run)
  nym-vpn-app = (pkgs.callPackage ../../package/nym-vpn-app.nix { }).overrideAttrs (old: {
    nativeBuildInputs = old.nativeBuildInputs ++ [ pkgs.makeShellWrapper ];
    postFixup = (old.postFixup or "") + ''
      mv $out/bin/nym-vpn-app $out/bin/.nym-vpn-app-gapps
      makeShellWrapper $out/bin/.nym-vpn-app-gapps $out/bin/nym-vpn-app --inherit-argv0 \
        --run 'systemctl --user start nym-session.service 2>/dev/null || true'
    '';
  });
  nym-wallet = pkgs.callPackage ../../package/nym-wallet.nix { };

  tor-browser-sandboxed = mkMinimalGui (
    { sloth, ... }:
    {
      app.package = pkgs-unstable.tor-browser; # Patched FFmpeg, as Firefox (see web)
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
  home.packages = with pkgs; [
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
