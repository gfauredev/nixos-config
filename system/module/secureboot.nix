{
  config,
  lib,
  ...
}:
let
  cfg = config.boot.lanzaboote;
  imp = config.filesystem.impermanence;
in
{
  boot = {
    loader.systemd-boot.enable = lib.mkForce false; # Disabled for secure boot
    lanzaboote = {
      enable = true;
      # Read keys directly from persistPath under impermanence so nixos-install (no bind mounts yet)
      # and early boot units always find them; impermanence.nix still bind-mounts /var/lib/sbctl for sbctl CLI
      pkiBundle = "${lib.optionalString imp.enable imp.persistPath}/var/lib/sbctl";
      configurationLimit = lib.mkDefault 6; # Prevent old UKIs from filling the /boot ESP
      settings.editor = lib.mkDefault false; # Prevent boot-time cmdline edits if Secure Boot is unenrolled/Setup Mode
    };
    # bootspec.enable = true; # Additional info for Secure Boot support
  };

  # Harden Lanzaboote's built-in fwupd-efi unit (which signs fwupd's UEFI capsule app into /run/fwupd-efi
  # and sets DisableShimForSecureBoot): skip cleanly when keys are not yet generated and sandbox the root signer
  systemd.services.fwupd-efi = lib.mkIf config.services.fwupd.enable {
    unitConfig.ConditionPathExists = toString cfg.privateKeyFile;
    serviceConfig = {
      UMask = "0022";
      PrivateNetwork = true;
      ProtectSystem = "strict";
      ProtectHome = true;
      PrivateTmp = true;
      NoNewPrivileges = true;
      RestrictNamespaces = true;
      RestrictAddressFamilies = "none";
      LockPersonality = true;
    };
  };
}
