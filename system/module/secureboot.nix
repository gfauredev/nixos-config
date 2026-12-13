{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.boot.lanzaboote;
  fwupdEfi = "${config.services.fwupd.package.fwupd-efi}/libexec/fwupd/efi";
in
{
  boot = {
    loader.systemd-boot.enable = lib.mkForce false; # Disabled for secure boot
    lanzaboote = {
      enable = true;
      pkiBundle = "/var/lib/sbctl";
      configurationLimit = lib.mkDefault 6; # Prevent old UKIs from filling the /boot ESP
      settings.editor = lib.mkDefault false; # Prevent boot-time cmdline edits if Secure Boot is unenrolled/Setup Mode
    };
    # bootspec.enable = true; # Additional info for Secure Boot support
  };

  # UEFI capsule (BIOS/EC) updates under Secure Boot: fwupd boots its own EFI app, which the firmware only runs if signed
  # by an enrolled key. Lanzaboote signs only the boot loader & UKIs, so sign fwupd's app with the same db key into
  # /run/fwupd-efi (fwupd's efi_app_location, its .signed variant is used when Secure Boot is on). NixOS ships no shim.
  services.fwupd.uefiCapsuleSettings.DisableShimForSecureBoot = lib.mkIf config.services.fwupd.enable true;
  systemd.services.fwupd-efi-sign = lib.mkIf config.services.fwupd.enable {
    description = "Sign fwupd EFI app with the Secure Boot db key";
    wantedBy = [
      "multi-user.target"
      "fwupd.service" # D-Bus activated: sign before any update request
    ];
    before = [ "fwupd.service" ];
    after = [ "systemd-tmpfiles-setup.service" ]; # /run/fwupd-efi populated by the NixOS fwupd module
    unitConfig.ConditionPathExists = "${cfg.pkiBundle}/keys/db/db.key"; # No keys yet: nothing to sign with
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true; # Re-run on rebuild when fwupd-efi (thus this unit) changes
      UMask = "0022";
      PrivateNetwork = true;
      ProtectSystem = "strict";
      ReadWritePaths = [ "/run/fwupd-efi" ];
      ProtectHome = true;
      PrivateTmp = true;
      NoNewPrivileges = true;
    };
    path = [
      pkgs.coreutils
      pkgs.sbsigntool
    ];
    script = ''
      install -d -m 0755 /run/fwupd-efi
      for app in ${fwupdEfi}/*.efi; do
        dst="/run/fwupd-efi/$(basename "$app").signed"
        sbsign --key ${cfg.pkiBundle}/keys/db/db.key --cert ${cfg.pkiBundle}/keys/db/db.pem \
          --output "$dst.tmp" "$app"
        mv -f "$dst.tmp" "$dst"
      done
    '';
  };
}
