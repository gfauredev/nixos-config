{ lib, pkgs, ... }:
{
  programs.foot = {
    enable = true;
    # server.enable = true;
    settings = {
      main.shell = "${pkgs.nushell}/bin/nu";
      # Keep ANSI black/bright-black legible against pitch-black #000000 background
      colors-dark = {
        regular0 = lib.mkForce "45475a";
        bright0 = lib.mkForce "6c7086";
      };
    };
  };
}
