# Example private Home Manager configuration (secrets, private accounts…)
{ config, ... }:
{
  # Point publicLocation at the nested public submodule when using a private wrapper flake
  publicLocation = "${config.location}/public";

  # Optional personal LTeX dictionaries stored in the private repo
  # xdg.configFile = {
  #   "ltex/fr.dict".source = config.lib.file.mkOutOfStoreSymlink "${config.location}/dict/fr";
  #   "ltex/en-GB.dict".source = config.lib.file.mkOutOfStoreSymlink "${config.location}/dict/en";
  #   "ltex/en-US.dict".source = config.lib.file.mkOutOfStoreSymlink "${config.location}/dict/en";
  # };
}
