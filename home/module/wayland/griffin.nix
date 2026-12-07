{
  lib,
  pkgs,
  config,
  ...
}:
let
  workspaces = import ./hyprland/workspace.nix { inherit pkgs config; };
  deskMonitor = "desc:Huawei Technologies Co. Inc. ZQE-CAA 0xC080F622";
  internalScale = 1.333333; # Exact 4/3 scale on 2256x1504 panel (1692x1128 logical)
  monitorOverrides = {
    dpp = deskMonitor; # Stable across USB-C ports
  };
in
{
  imports = [ ./default.nix ];

  programs.waybar.settings.bottomBar.temperature = {
    hwmon-path-abs = "/sys/devices/platform/coretemp.0/hwmon";
    input-filename = "temp1_input";
  };

  wayland.windowManager.hyprland = {
    settings = {
      # See https://wiki.hyprland.org/Configuring/Monitors
      # Griffin (Framework Laptop 13) monitors
      monitor = [
        {
          output = "eDP-1"; # Griffin’s internal monitor, exact 4/3 scale (1692x1128 logical)
          mode = "2256x1504@60.00";
          position = "0x0";
          scale = internalScale;
        }
        # Center above internal display: (3440-(2256/(4/3)))/2 = 874
        {
          output = deskMonitor;
          mode = "3440x1440@59.97"; # Higher rates causes micro blanks
          position = "-874x-1440";
          scale = 1;
        }
        {
          output = ""; # Default to above for other monitors
          mode = "preferred";
          position = "auto-up";
          scale = 1;
        }
      ];
      # Griffin (Framework Laptop 13) workspaces (every port is DP over USB-C)
      workspace_rule = lib.mapAttrsToList (_: ws: {
        workspace = "name:${ws.name}";
        monitor = monitorOverrides.${ws.name} or ws.monitor;
        default = true;
      }) (lib.filterAttrs (_: ws: ws ? monitor) workspaces);
      env = [
        {
          _args = [
            "GDK_SCALE" # GTK integer scale factor on Xwayland
            "1"
          ];
        }
        {
          _args = [
            "GDK_DPI_SCALE" # Fractional text/UI scaling on Xwayland (matches eDP-1 scale)
            (toString internalScale)
          ];
        }
      ];
    };
  };
}
