{
  pkgs,
  pkgs-unstable,
  ...
}: # Engineering, electronics (EDA), 3D CAD & printing
{
  home.packages = with pkgs; [
    dfu-util # Device Firmware Upgrade USB utility
    rpi-imager # Raspberry Pi OS imager
    kicad # Electronics (EDA) software
    ngspice # Electronic circuit simulator
    qucs-s # Electronics simulations
    openscad-unstable # Code based 3D CAD
    pkgs-unstable.orca-slicer # G-code generator for 3D printers…
    pkgs-unstable.qFlipper # Flipper Zero Software
  ];
}
