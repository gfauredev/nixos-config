{
  lib,
  pkgs,
  config,
  ...
}:
let
  workspaces = import ./hyprland/workspace.nix { inherit pkgs config; };
in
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
      workspace_rule = lib.mapAttrsToList (_: ws: {
        workspace = "name:${ws.name}";
        inherit (ws) monitor;
        default = true;
      }) (lib.filterAttrs (_: ws: ws ? monitor) workspaces);
    };
  };
}
