{ config, ... }:
{
  programs.nushell.shellAliases = import ./alias-set.nix {
    editor = config.home.sessionVariables.EDITOR;
    pager = config.home.sessionVariables.PAGER;
  };
}
