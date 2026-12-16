{ pkgs, ... }: # Photo & Image Edition
{
  home.packages = with pkgs; [
    gimp3-with-plugins # Raster image editor
    # inkscape # Vector image editor
    lorien # Infinite canvas drawing/note-taking app
    # friction-graphics # Motion graphics vector raster
    # darktable # RAW pictures editor
    # krita # Raster image painting/drawing editor
  ];
}
