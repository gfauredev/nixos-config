# Example shared private Home Manager configuration (applied to every user)
# Keep per-user identities, SSH keys, and private repos in ./<user>.nix with a per-user SOPS file
# (secret/user/<user>.yaml, see ./gf.nix), so users never receive or decrypt each other's secrets.
_: {
  # Optional personal LTeX dictionaries stored in the private repo (change `_:` to `{ config, ... }:`, and
  # uncomment the matching ltex `dictionary` settings in home/module/editor/helix, which nothing reads yet)
  # xdg.configFile = {
  #   "ltex/fr.dict".source = config.lib.file.mkOutOfStoreSymlink "${config.location.private}/dict/fr";
  #   "ltex/en-GB.dict".source = config.lib.file.mkOutOfStoreSymlink "${config.location.private}/dict/en";
  #   "ltex/en-US.dict".source = config.lib.file.mkOutOfStoreSymlink "${config.location.private}/dict/en";
  # };
}
