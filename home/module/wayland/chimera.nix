{ ... }:
{
  imports = [ ./default.nix ];

  wayland.windowManager.hyprland = {
    settings = {
      # See https://wiki.hyprland.org/Configuring/Monitors
      # Chimera (HP laptop) monitors
      monitor = [
        {
          output = ""; # Default to above for other monitors
          mode = "preferred";
          position = "auto-up";
          scale = 1;
        }
      ];
      # See https://wiki.hyprland.org/Configuring/Workspace-Rules
      workspace_rule = [
        {
          workspace = "name:int";
          monitor = "eDP-1";
          default = true;
        }
        {
          workspace = "name:dpp";
          monitor = "DP-1";
          default = true;
        }
        {
          workspace = "name:hdm";
          monitor = "DP-3";
          default = true;
        }
      ];
    };
  };
}
