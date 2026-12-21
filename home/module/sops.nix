{
  config,
  lib,
  ...
}: # Encrypted user secrets via sops-nix (Radicle identity…), active when secrets.sopsFile is set
let
  cfg = config.secrets;
  radicleKeys = "${config.home.homeDirectory}/.radicle/keys";
in
{
  config = lib.mkIf (cfg.sopsFile != null) {
    sops = {
      defaultSopsFile = cfg.sopsFile;
      age.keyFile = "${config.xdg.configHome}/sops/age/key.txt"; # This user's own age key (recipient of their per-user sopsFile), see README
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

    # The node needs its keys, linked once the sops-nix user service has decrypted them
    systemd.user.services.radicle-node.Unit =
      lib.mkIf (cfg.radicle.enable && config.services.radicle.node.enable)
        {
          Wants = [ "sops-nix.service" ];
          After = [ "sops-nix.service" ];
        };
  };
}
