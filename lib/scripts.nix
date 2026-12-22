{
  lib,
  pkgs,
}:
let
  inherit (import ./default.nix { inherit lib; }) readScript;
in
{
  dateEdit = pkgs.writeShellApplication {
    name = "de";
    runtimeInputs = [ pkgs.coreutils ];
    text = readScript ../home/module/shell/script/date-edit.sh;
  };

  extract = pkgs.writeShellApplication {
    name = "ex";
    runtimeInputs = with pkgs; [
      _7zz-rar
      brotli
      bzip2
      coreutils
      gzip
      libarchive
      lz4
      squashfsTools
      trash-cli
      xz
      zstd
    ];
    text = readScript ../home/module/shell/script/extract.sh;
  };

  usbMount = pkgs.writeShellApplication {
    name = "mount.usb";
    runtimeInputs = with pkgs; [
      coreutils
      gnugrep
      smartmontools
      udisks
      util-linux
    ];
    text = readScript ../home/module/shell/script/usb.sh;
  };

  # Wraps harper-ls to skip non-English Markdown, by front matter or file name
  harperLangFilter = pkgs.writers.writePython3Bin "harper-lang-filter" {
    flakeIgnore = [ "E501" ]; # Long lines
  } (builtins.readFile ../home/module/editor/helix/script/harper-lang-filter.py);

  release = pkgs.writeShellApplication {
    name = "release";
    runtimeInputs = with pkgs; [
      coreutils
      git
      gnugrep
    ];
    text = readScript ../home/module/shell/script/release.sh;
  };

  timezone = pkgs.writeShellApplication {
    name = "tz";
    runtimeInputs = with pkgs; [
      curl
      gnugrep
      systemd
    ];
    text = ''
      tz=$(curl -fsS --connect-timeout 5 --max-time 15 https://ipapi.co/timezone) &&
        [ -n "$tz" ] &&
        timedatectl list-timezones | grep -Fxq "$tz" &&
        timedatectl set-timezone "$tz"
    '';
  };
}
