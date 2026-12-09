rec {
  users = {
    gf = rec {
      name = "gf"; # Initials # Used by Home-Manager before NixOS sets it
      home = "/home/${name}"; # Used by Home-Manager before NixOS sets it
      isNormalUser = true;
      # Acknowledged: inline hashedPassword is written to the world-readable /nix/store (prefer hashedPasswordFile / sops-nix on multi-user systems)
      hashedPassword = "$6$placeholder$00000000000000000000000000000000000000000000000000000000000000000000000000000000000000";
      description = "Guilhem Fauré"; # Myself
      homeMode = "700"; # No permissions for others
      useDefaultShell = true; # The only one allowed
      group = "users"; # Primary (default) group
      extraGroups = [
        "wheel" # Act as root (also authorizes polkit prompts for libvirtd, etc.)
        "audio" # Realtime audio limits and hardware timer access
        "uucp" # Connect to serial ports
        "lp" # Manage printing & scanning devices & configs
        "video" # Brightness controls
        "dialout" # Connect to serial ports
        "networkmanager" # Manage networks
        "scanner" # Manage scanning
        "kvm" # Hardware virtualization acceleration
        # Custom groups
        "mtp" # Transfer files with Android devices
        "plugdev" # Devkits & embedded programmers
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
