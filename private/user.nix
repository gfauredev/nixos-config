rec {
  users = {
    gf = rec {
      name = "gf"; # Initials # Used by Home-Manager before NixOS sets it
      home = "/home/${name}"; # Used by Home-Manager before NixOS sets it
      isNormalUser = true;
      hashedPassword = "$6$placeholder$00000000000000000000000000000000000000000000000000000000000000000000000000000000000000";
      description = "Guilhem Fauré"; # Myself
      homeMode = "700"; # No permissions for others
      useDefaultShell = true; # The only one allowed
      group = "users"; # Primary (default) group
      extraGroups = [
        "wheel" # Act as root
        "uucp" # Connect to serial ports
        "lp" # Manage printing & scanning devices & configs
        "video" # Brightness controls
        "dialout" # Connect to serial ports
        "networkmanager" # Manage networks
        "scanner" # Manage scanning
        "libvirtd" # Use KVM hypervisor
        "input" # Brightness controls among others
        "kvm" # Virtualization?
        "wireshark" # Use wireshark without root
        # Custom groups
        "mtp" # Transfer files with Android devices
        "plugdev" # Devkits?
        "uinput" # Use uinput devices
        "wg" # WireGuard without sudo
      ];
    };
  };
  users-extended = {
    gf = users.gf // {
      email = "me@mydoma.in"; # Email
    };
  };
}
