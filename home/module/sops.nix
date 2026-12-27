{
  config,
  lib,
  ...
}: # Encrypted user secrets via sops-nix (active when secrets.sopsFile is set)
# To generate keys:
# KEYDIR=~/.config/sops/age # For admin/user key
# KEYDIR=/var/lib/sops-nix # For host key, subsequent commands as root
# KEYDIR=/persist/var/lib/sops-nix # Host key with root impermanence, subsequent commands as root
# install -d -m 0700 "$KEYDIR"
# age-keygen -o "$KEYDIR/keys.txt"
# chmod 0600 "$KEYDIR/keys.txt"
# age-keygen -y "$KEYDIR/keys.txt" # Copy this as this user's key in .sops.yaml
let
  cfg = config.secrets;
  radicleKeys = "${config.home.homeDirectory}/.radicle/keys";
in
{
  config = lib.mkIf (cfg.sopsFile != null) {
    sops = {
      defaultSopsFile = cfg.sopsFile;
      age.keyFile = "${config.xdg.configHome}/sops/age/keys.txt"; # Matches sops CLI default (sops-nix requires it explicitly)
      # Decrypted into $XDG_RUNTIME_DIR/secrets.d (tmpfs) by the sops-nix user service, symlinked where expected
      secrets = lib.mkIf cfg.radicle.enable {
        "radicle/key".path = "${radicleKeys}/radicle";
        "radicle/pub".path = "${radicleKeys}/radicle.pub";
      };
    };

    home.activation = lib.mkIf cfg.radicle.enable {
      # sops-nix deletes whatever file stands where it links a secret: keep a key made by `rad auth` aside
      radicleKeysPreSops = lib.hm.dag.entryBetween [ "sops-nix" ] [ "writeBoundary" ] ''
        for key in ${lib.escapeShellArg radicleKeys}/radicle ${lib.escapeShellArg radicleKeys}/radicle.pub; do
          if [ -f "$key" ] && [ ! -L "$key" ] && [ ! -e "$key.pre-sops" ]; then
            verboseEcho "Moving $key to $key.pre-sops (now provisioned by sops-nix)"
            run mv "$key" "$key.pre-sops"
          fi
        done
      '';
    };

    # These need their secrets, linked once the sops-nix user service has decrypted them
    systemd.user.services =
      let
        afterSecrets = {
          Wants = [ "sops-nix.service" ];
          After = [ "sops-nix.service" ];
        };
      in
      {
        radicle-node.Unit = lib.mkIf (
          cfg.radicle.enable && config.services.radicle.node.enable
        ) afterSecrets;
        # Reads guiCredentials.passwordFile, and configures neither devices nor folders if it fails
        syncthing-init.Unit = lib.mkIf (
          config.services.syncthing.enable && config.services.syncthing.guiCredentials != null
        ) afterSecrets;
      };
  };
}
