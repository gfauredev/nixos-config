{ lib }:
{
  # Strip the leading shebang line (#!/bin/sh, #!/usr/bin/env bash…) when embedding standalone script files into
  # writeShellApplication text, systemd script or activation snippets
  readScript =
    path:
    let
      content = builtins.readFile path;
    in
    if lib.hasPrefix "#!" content then
      lib.concatStringsSep "\n" (lib.drop 1 (lib.splitString "\n" content))
    else
      content;

  # flake8 errors ignored when building Python scripts (writePython3…): long lines, and what contradicts `ruff format`
  # (setting any drops flake8’s default ignore list, which has W503)
  flakeIgnore = [
    "E203" # Whitespace before ":"
    "E501" # Long lines
    "W503" # Line break before binary operator
  ];

  # Single source of truth for Btrfs hibernation swapfile setup instructions
  swapfileInstructions = ''
    sudo btrfs filesystem mkswapfile --size 16448M --uuid clear /swap/swapfile
    sudo swapon /swap/swapfile'';
}
