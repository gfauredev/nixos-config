rec {
  users = {
    gf = rec {
      name = "gf"; # Initials # Used by Home-Manager before NixOS sets it
      home = "/home/${name}"; # Used by Home-Manager before NixOS sets it
      uid = 1000; # Pinned for NixOS and Home-Manager alike (names per-user dirs like .Trash-1000)
      isNormalUser = true;
      # Password hash is encrypted in private/secret/secret.yaml and provisioned via hashedPasswordFile in system/module/sops.nix (public), enabled by secrets.sopsFile in private/flake.nix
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
