# Example private Home Manager configuration (secrets, private accounts…)
_: {
  # Optional personal LTeX dictionaries stored in the private repo (change `_:` to `{ config, ... }:`, and
  # uncomment the matching ltex `dictionary` settings in home/module/editor/helix, which nothing reads yet)
  # xdg.configFile = {
  #   "ltex/fr.dict".source = config.lib.file.mkOutOfStoreSymlink "${config.location.private}/dict/fr";
  #   "ltex/en-GB.dict".source = config.lib.file.mkOutOfStoreSymlink "${config.location.private}/dict/en";
  #   "ltex/en-US.dict".source = config.lib.file.mkOutOfStoreSymlink "${config.location.private}/dict/en";
  # };

  # Radicle identity from secret/secret.yaml (decrypted with ~/.config/sops/age/key.txt into $XDG_RUNTIME_DIR, linked
  # as ~/.radicle/keys/radicle & radicle.pub; a key file already there is moved to *.pre-sops on the first switch).
  # Add it with `sops secret/secret.yaml`, from an existing identity (`cat ~/.radicle/keys/radicle{,.pub}`) or a new
  # one (`RAD_HOME=$(mktemp -d) rad auth --alias <alias>`, then the same files under that RAD_HOME):
  #   radicle:
  #     key: |
  #       -----BEGIN OPENSSH PRIVATE KEY-----
  #       …
  #       -----END OPENSSH PRIVATE KEY-----
  #     pub: ssh-ed25519 AAAA…
  # A key without passphrase (empty at `rad auth`) needs no unlocking, sops encrypts it at rest; with one, unlock it
  # per session with `rad auth` (ssh-agent) or set RAD_PASSPHRASE for the node
  # secrets.radicle.enable = true;
}
