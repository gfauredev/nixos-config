{
  lib,
  appimageTools,
  fetchurl,
}:

let
  pname = "nym-wallet";
  version = "1.2.24";

  src = fetchurl {
    url = "https://github.com/nymtech/nym/releases/download/nym-wallet-v${version}/NymWallet_${version}_amd64.AppImage";
    hash = "sha256-qptKzFxjKB/WB/cq4HPOxAejOo6vOiEb19JSJUbnAAQ=";
  };

  appimageContents = appimageTools.extract {
    inherit pname version src;
  };
in
appimageTools.wrapType2 {
  inherit pname version src;

  extraPkgs =
    pkgs: with pkgs; [
      glib
      gtk3
      libayatana-appindicator
      webkitgtk_4_1
      xdg-utils
    ];

  extraInstallCommands = ''
    install -Dm644 "${appimageContents}/NymWallet.desktop" "$out/share/applications/NymWallet.desktop"
    substituteInPlace "$out/share/applications/NymWallet.desktop" \
      --replace-fail "Exec=NymWallet" "Exec=$out/bin/${pname}"
    mkdir -p "$out/share"
    cp -r "${appimageContents}/usr/share/icons" "$out/share/"
  '';

  meta = {
    description = "Nym desktop wallet for NYM tokens, delegation, and mixnode bonding";
    homepage = "https://nym.com";
    changelog = "https://github.com/nymtech/nym/releases/tag/nym-wallet-v${version}";
    license = lib.licenses.asl20;
    sourceProvenance = [ lib.sourceTypes.binaryNativeCode ];
    platforms = [ "x86_64-linux" ];
    mainProgram = "nym-wallet";
  };
}
