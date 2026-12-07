{ lib }:
{
  # Strip leading POSIX shebang when embedding standalone .sh files into writeShellApplication
  readScript = path: lib.removePrefix "#!/bin/sh\n" (builtins.readFile path);

  # Single source of truth for Btrfs hibernation swapfile setup instructions
  swapfileInstructions = ''
    sudo btrfs filesystem mkswapfile --size 16448M --uuid clear /swap/swapfile
    sudo swapon /swap/swapfile
    sudo btrfs inspect-internal map-swapfile -r /swap/swapfile # to set resume_offset kernel param'';
}
