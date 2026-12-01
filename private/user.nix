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
        "adbusers" # Connect to Android devices
        "input" # Brightness controls among others
        "jackaudio" # JACK
        "dialout" # Connect to serial ports
        "docker" # Use Docker container manager
        "fuse" # Mount USB keys and other filesystems
        "keyd" # Use app-specific keyd remaps
        "kvm" # In case
        "libvirt" # Use KVM hypervisor
        "libvirtd" # Use KVM hypervisor
        "lp" # Manage printing & scanning devices & configs
        "networkmanager" # Manage networks
        "realtime" # Preempt CPU for real time
        "scanner" # Manage scanning
        "uucp" # Connect to serial ports
        "vboxusers" # Use VirtualBox hypervisor
        "video" # Brightness controls
        "wireshark" # Use wireshark without root
        # Custom groups
        "plugdev"
        "mtp" # Transfer files with Android devices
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
