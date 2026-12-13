# Example private Home Manager configuration (secrets, private accounts…)
_: {
  # Optional personal LTeX dictionaries stored in the private repo (change `_:` to `{ config, ... }:`, and
  # uncomment the matching ltex `dictionary` settings in home/module/editor/helix, which nothing reads yet)
  # xdg.configFile = {
  #   "ltex/fr.dict".source = config.lib.file.mkOutOfStoreSymlink "${config.location.private}/dict/fr";
  #   "ltex/en-GB.dict".source = config.lib.file.mkOutOfStoreSymlink "${config.location.private}/dict/en";
  #   "ltex/en-US.dict".source = config.lib.file.mkOutOfStoreSymlink "${config.location.private}/dict/en";
  # };
}
