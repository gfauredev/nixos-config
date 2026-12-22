{
  lib,
  pkgs,
  config,
  ...
}:
let
  workspaces = import ./hyprland/workspace.nix { inherit pkgs config; };
  deskMonitor = "desc:Huawei Technologies Co. Inc. ZQE-CAA 0xC080F622";
  niriDeskMonitor = "Huawei Technologies Co., Inc. ZQE-CAA 0xC080F622"; # Hyprland drops the comma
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
    };
  };

  # Same monitors on Niri (see `niri msg outputs`), which auto-places the ones not listed
  wayland.windowManager.niri = {
    workspaceMonitors.dpp = niriDeskMonitor;
    settings._children = [
      {
        output = {
          _args = [ "eDP-1" ];
          mode = "2256x1504@59.999";
          scale = internalScale;
          position._props = {
            x = 0;
            y = 0;
          };
        };
      }
      {
        output = {
          _args = [ niriDeskMonitor ];
          # Niri wants the exact rate, and falls back to the monitor's preferred mode otherwise
          mode = "3440x1440@59.973";
          scale = 1;
          position._props = {
            x = -874;
            y = -1440;
          };
          layout.default-column-width.proportion = 0.5; # Wide enough for two windows side by side
        };
      }
    ];
  };

  # Exported to systemd --user by UWSM so app.slice / Vicinae apps also receive Xwayland GTK scaling
  xdg.configFile."uwsm/env-hyprland".text = ''
    export GDK_SCALE=1
  '';
}
