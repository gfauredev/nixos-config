{
  lib,
  stdenvNoCC,
  fetchurl,
  autoPatchelfHook,
  dpkg,
  wrapGAppsHook3,
  cairo,
  dbus,
  gdk-pixbuf,
  glib,
  glibc,
  gtk3,
  libayatana-appindicator,
  libsoup_3,
  openssl,
  stdenv,
  webkitgtk_4_1,
  xdg-utils,
}:

stdenvNoCC.mkDerivation (finalAttrs: {
  pname = "nym-vpn-app";
  version = "2026.17.0";

  src = fetchurl {
    url = "https://github.com/nymtech/nym-vpn-client/releases/download/nym-vpn-v${finalAttrs.version}/nym-vpn-app_${finalAttrs.version}_amd64.deb";
    hash = "sha256-0W3WmYy+1bhBpfBc5apFVV9ck8ql05F+neMB8gKwYiE=";
  };

  nativeBuildInputs = [
    autoPatchelfHook
    dpkg
    wrapGAppsHook3
  ];

  buildInputs = [
    cairo
    dbus
    gdk-pixbuf
    glib
    glibc
    gtk3
    libayatana-appindicator
    libsoup_3
    openssl
    stdenv.cc.cc.lib
    webkitgtk_4_1
  ];

  # libayatana-appindicator is loaded via dlopen at runtime for system tray integration
  runtimeDependencies = [
    libayatana-appindicator
  ];

  unpackPhase = ''
    runHook preUnpack
    dpkg-deb -x "$src" .
    runHook postUnpack
  '';

  dontConfigure = true;
  dontBuild = true;

  installPhase = ''
    runHook preInstall

    install -Dm755 usr/bin/nym-vpn-app $out/bin/nym-vpn-app
    mkdir -p $out/share
    cp -r usr/share/icons $out/share/
    install -Dm644 usr/share/applications/NymVPN.desktop $out/share/applications/NymVPN.desktop
    substituteInPlace $out/share/applications/NymVPN.desktop \
      --replace-fail "Categories=" "Categories=Network;Security;" \
      --replace-fail "Exec=env LOG_FILE=1 RUST_LOG=info,nym_vpn_app=debug nym-vpn-app" "Exec=env LOG_FILE=1 RUST_LOG=info,nym_vpn_app=debug $out/bin/nym-vpn-app %U" \
      --replace-fail "MimeType=x-scheme-handler/nymvpn" "MimeType=x-scheme-handler/nymvpn;x-scheme-handler/nym-vpn;"

    runHook postInstall
  '';

  preFixup = ''
    gappsWrapperArgs+=(
      --suffix PATH : ${lib.makeBinPath [ xdg-utils ]}
    )
  '';

  meta = {
    description = "NymVPN desktop client for the Nym mixnet and multi-hop AmneziaWG VPN";
    homepage = "https://nym.com";
    changelog = "https://github.com/nymtech/nym-vpn-client/releases/tag/nym-vpn-v${finalAttrs.version}";
    license = lib.licenses.gpl3Only;
    sourceProvenance = [ lib.sourceTypes.binaryNativeCode ];
    platforms = [ "x86_64-linux" ];
    mainProgram = "nym-vpn-app";
  };
})
