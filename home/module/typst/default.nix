{ pkgs, config, ... }:
{
  home.packages = with pkgs; [ typst ]; # Advanced document processor
  xdg.dataFile."typst/packages/local" = {
    # recursive = true; # Link Typst library
    source = config.lib.file.mkOutOfStoreSymlink "${config.publicLocation}/home/module/typst/";
  };
}
