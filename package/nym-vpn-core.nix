{
  lib,
  stdenvNoCC,
  fetchurl,
  autoPatchelfHook,
  dbus,
  glibc,
  libmnl,
  libnftnl,
  openssl,
  stdenv,
}:

stdenvNoCC.mkDerivation (finalAttrs: {
  pname = "nym-vpn-core";
  version = "2026.17.0";

  src = fetchurl {
    url = "https://github.com/nymtech/nym-vpn-client/releases/download/nym-vpn-v${finalAttrs.version}/nym-vpn-core-v${finalAttrs.version}_linux_x86_64.tar.gz";
    hash = "sha256-IxLAi942bzSxiJLysxVUx//xT0uP1ZwqQ2u7GgA7kjg=";
  };

  nativeBuildInputs = [
    autoPatchelfHook
  ];

  buildInputs = [
    dbus
    glibc
    libmnl
    libnftnl
    openssl
    stdenv.cc.cc.lib
  ];

  dontConfigure = true;
  dontBuild = true;

  installPhase = ''
    runHook preInstall

    mkdir -p $out/bin
    for bin in nym-vpnd nym-vpnc nym-exclude nym-diagnostic nym-socks5-proxy nm-nymvpn-service; do
      if [ -f "$bin" ]; then
        install -Dm755 "$bin" "$out/bin/$bin"
      fi
    done

    runHook postInstall
  '';

  doInstallCheck = true;
  installCheckPhase = ''
    runHook preInstallCheck
    $out/bin/nym-vpnc --version
    $out/bin/nym-vpnd --version
    runHook postInstallCheck
  '';

  meta = {
    description = "NymVPN core daemon (nym-vpnd) and CLI (nym-vpnc) for the Nym mixnet and AmneziaWG VPN";
    homepage = "https://nym.com";
    changelog = "https://github.com/nymtech/nym-vpn-client/releases/tag/nym-vpn-v${finalAttrs.version}";
    license = lib.licenses.gpl3Only;
    sourceProvenance = [ lib.sourceTypes.binaryNativeCode ];
    platforms = [ "x86_64-linux" ];
    mainProgram = "nym-vpnc";
  };
})
