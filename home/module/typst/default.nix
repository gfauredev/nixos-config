{ pkgs, config, ... }:
{
  home.packages = with pkgs; [ typst ]; # Advanced document processor
  xdg.dataFile."typst/packages/local".source =
    config.lib.file.mkOutOfStoreSymlink "${config.location.public}/home/module/typst/";
}
