{
  config,
  lib,
  pkgs,
  ...
}:
let
  inherit (import ../../../../lib { inherit lib; }) swapfileInstructions;
in
{
  home.packages = with pkgs; [
    nu_scripts # Additional community scripts
    nufmt # Nushell formatter
  ];
  services = {
    gpg-agent.enableNushellIntegration = true;
  };
  programs = {
    nushell = {
      enable = true;
      configFile.source = ./config.nu;
      loadSessionVariables = false; # Should be done manually below
      environmentVariables = config.home.sessionVariables // {
        PROMPT_COMMAND_RIGHT = ""; # Remove date & time from Nushell prompt
        SWAPFILE_INSTRUCTIONS = swapfileInstructions;
      };
      settings = {
        rm.always_trash = true;
        show_banner = false;
      };
      plugins = with pkgs.nushellPlugins; [
        # skim # Fuzzy finder
        query # Query JSON, XML, web data
        # net # List network interfaces
        # dbus # Communicate with D-BUS
        # units # Convert between units
        gstat # Git status
        # polars # Work with polars dataframes (heavy; use via devShell when needed)
        formats # Convert eml, ics, ini, vcf to Nushell tables
        # highlight # Syntax highlighting (like bat)
      ];
    };
    zoxide.enableNushellIntegration = true;
    broot.enableNushellIntegration = true;
    atuin.enableNushellIntegration = true;
    carapace.enableNushellIntegration = true;
    direnv.enableNushellIntegration = true;
    eza.enableNushellIntegration = false;
  };
}
