{
  lib,
  config,
  ...
}: # Terminal emulators
{
  imports = [
    ./ghostty
    ./foot
    ./warp
  ];
  options.term =
    with lib;
    let
      inherit (types) str;
    in
    {
      name = mkOption {
        type = str;
        default = "ghostty";
        description = "Main terminal window title or class";
      };
      cmd = mkOption {
        type = str;
        default = "ghostty"; # Main, full-featured terminal
        description = "Main terminal command";
      };
      newWindow = mkOption {
        type = str;
        default = "ghostty +new-window"; # Synchronous D-Bus IPC to single-instance daemon
        description = "Command to open a new main terminal window";
      };
      desktop = mkOption {
        type = str;
        default = "com.mitchellh.ghostty";
        description = "Main terminal desktop entry name (without .desktop)";
      };
      exec = mkOption {
        type = str;
        default = "-e";
        description = "Main terminal option to execute a command";
      };
      cwd = mkOption {
        type = str;
        default = "--working-directory"; # Single-instance daemon would otherwise open in its own cwd (~)
        description = "Main terminal new window option to set the working directory (followed by =PATH)";
      };
      alt = {
        name = mkOption {
          type = str;
          default = "foot";
          description = "Alternative terminal window title or class";
        };
        cmd = mkOption {
          type = str;
          default = "foot"; # Alternative, fallback terminal
          description = "Alternative terminal command";
        };
        exec = mkOption {
          type = str;
          default = "-e";
          description = "Alternative terminal option to execute a command";
        };
      };
      # alt = {
      #   name = mkOption {
      #     type = str;
      #     default = "alacritty";
      #     description = "Alternative terminal window title or class";
      #   };
      #   cmd = mkOption {
      #     type = str;
      #     default = "alacritty"; # Alternative, fallback terminal
      #     description = "Alternative terminal command";
      #   };
      #   exec = mkOption {
      #     type = str;
      #     default = "--command";
      #     description = "Alternative terminal option to execute a command";
      #   };
      # };
    };
  config.home.sessionVariables.TERMINAL = config.term.cmd; # Default terminal emulator
  # config.home.packages = with pkgs; [ kitty ];
}
