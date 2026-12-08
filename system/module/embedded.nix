{ pkgs, ... }: # Embedded development, serial consoles, JTAG/SWD programmers & hardware devices
{
  hardware.flipperzero.enable = true;

  services.udev = {
    packages = [
      pkgs.openocd
      # pkgs.android-udev-rules # Talk to Android devices
    ];
    extraRules = ''
      SUBSYSTEM=="usb", ATTR{manufacturer}=="NVIDIA Corp.", ATTR{product}=="APX", MODE="0660", GROUP="plugdev", TAG+="uaccess"
      SUBSYSTEM=="usb", ATTR{idVendor}=="057e", ATTR{idProduct}=="3000", MODE="0660", GROUP="plugdev", TAG+="uaccess"
      SUBSYSTEM=="usb", ATTR{idVendor}=="0955", ATTR{idProduct}=="7321", MODE="0660", GROUP="plugdev", TAG+="uaccess"

      SUBSYSTEM=="usb", ATTR{idVendor}=="09fb", ATTR{idProduct}=="6001", MODE="0660", GROUP="plugdev", TAG+="uaccess"
      SUBSYSTEM=="usb", ATTR{idVendor}=="09fb", ATTR{idProduct}=="6002", MODE="0660", GROUP="plugdev", TAG+="uaccess"
      SUBSYSTEM=="usb", ATTR{idVendor}=="09fb", ATTR{idProduct}=="6003", MODE="0660", GROUP="plugdev", TAG+="uaccess"
      SUBSYSTEM=="usb", ATTR{idVendor}=="09fb", ATTR{idProduct}=="6010", MODE="0660", GROUP="plugdev", TAG+="uaccess"
      SUBSYSTEM=="usb", ATTR{idVendor}=="09fb", ATTR{idProduct}=="6810", MODE="0660", GROUP="plugdev", TAG+="uaccess"
    '';
  };

  environment.systemPackages = with pkgs; [
    tio # Serial console
  ];
}
