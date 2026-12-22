{
  config,
  lib,
  pkgs,
  ...
}:
let
  workspaces = import ../hyprland/workspace.nix { inherit pkgs config; };
  workspaceIcons = builtins.listToAttrs (
    lib.unique (lib.mapAttrsToList (_: ws: lib.nameValuePair ws.name ws.icon) workspaces)
  );
in
{
  programs.waybar = {
    enable = true;
    # Waybar 0.16.0 refuses dbusmenu layouts whose children are tuples (Proton VPN…): right-click shows no menu
    # https://github.com/Alexays/Waybar/issues/5477, fix from unmerged https://github.com/Alexays/Waybar/pull/5488
    # Applied unconditionally so the build fails (drop the patch then) once upstream ships it
    package = pkgs.waybar.overrideAttrs (old: {
      patches = (old.patches or [ ]) ++ [ ./tray-dbusmenu-child-nodes.patch ];
    });
    systemd.enable = true;
    settings = {
      bottomBar = {
        layer = "top";
        position = "bottom";
        margin = null;

        modules-left = [
          "battery"
          "temperature"
          "cpu"
          "memory"
          "network"
        ];
        # Waybar leaves out the modules of the compositor not running
        modules-center = [
          "hyprland/workspaces"
          "hyprland/window"
          "niri/workspaces"
          "niri/window"
        ];
        modules-right = [
          "tray"
          "mpris"
          "pulseaudio"
          "clock"
        ];

        battery = {
          interval = 20;
          full-at = 95;
          states = {
            notfull = 85;
            low = 30;
            warning = 25;
            critical = 15;
          };
          format-icons = [
            "󰂎"
            "󰁺"
            "󰁻"
            "󰁼"
            "󰁽"
            "󰁾"
            "󰂀"
            "󰂁"
            "󰂂"
            "󰁹"
          ];
          # format-icons = [ "" "" "" "" "" ]; # FA
          # format-time = "{H}:{m}";
          format-critical = "{icon} {capacity} %";
          format = "{icon} {power:4.2f}";
          format-charging-notfull = "  {power:4.2f}";
          format-charging = " {power:4.2f}"; # When above 85% (full)
          tooltip = false;
          # max-length = 8;
        };

        temperature = {
          interval = 10;
          critical-threshold = 75;
          format = "{icon} {temperatureC}";
          format-icons = [
            ""
            ""
            ""
            ""
            ""
          ]; # FA
          tooltip = false;
          # max-length = 6;
        };

        cpu = {
          interval = 5;
          states = {
            warning = 60;
            critical = 80;
          };
          # format = "󰻠 {usage}";
          format = " {usage}";
          tooltip = false;
          # max-length = 6;
        };

        memory = {
          interval = 10;
          states = {
            warning = 60;
            critical = 80;
          };
          format = " {percentage}";
          tooltip = false;
          # max-length = 6;
        };

        network = {
          interval = 15;
          format = "󰈂 {ifname}";
          format-wifi = "{icon} {ipaddr}/{cidr}";
          format-icons = [
            "󰤯"
            "󰤟"
            "󰤢"
            "󰤥"
            "󰤨"
          ];
          format-ethernet = "󰈀 {ipaddr}/{cidr}";
          format-disconnected = "󰤮 {ifname}";
          tooltip = false;
          # max-length = 20;
        };

        pulseaudio = {
          format = "{icon} {volume} {format_source}";
          format-bluetooth = "{icon}  {volume} {format_source}";
          format-bluetooth-muted = "{icon}  󰸈 {format_source}";
          format-muted = "󰸈 {format_source}";
          format-source = " {volume}";
          format-source-muted = " ";
          format-icons = {
            headphone = "";
            hands-free = "";
            headset = "";
            phone = "";
            portable = "";
            car = "";
            default = [
              ""
              " "
              " "
            ];
          };
          tooltip = false;
          ignored-sinks = [ "Easy Effects Sink" ];
          # max-length = 20;
        };

        "hyprland/workspaces" = {
          on-click = null;
          all-outputs = false;
          format = "{icon}";
          format-icons = workspaceIcons;
        };

        "hyprland/window" = {
          format = "{title}";
          icon = true;
          tooltip = false;
          # max-length = lib.mkDefault 400;
        };

        "niri/workspaces" = {
          display-condition = "only-populated"; # Named workspaces always exist, unlike on Hyprland
          format = "{icon}";
          format-icons = workspaceIcons;
        };

        "niri/window" = {
          format = "{title}";
          icon = true;
          tooltip = false;
        };

        tray.spacing = 3;

        mpris = {
          format = lib.mkDefault "{player_icon} {status_icon} {dynamic}";
          dynamic-len = lib.mkDefault 20;
          player-icons = {
            default = "";
            spotify = "";
            spotifyd = "";
            mpv = "";
            firefox = "";
            brave = "󰖟";
            chromium = "";
            nyxt = "󰖟";
          };
          status-icons = {
            stopped = "";
            playing = "";
            paused = "󰏤";
          };
        };

        clock = {
          # timezone = "Europe/Paris"; # Should use localtimed provided one
          # format = "{: %H:%M  %a %d %b}";
          format = "{:%H:%M %a %d %b}";
          tooltip = false;
          # max-length = 30;
        };
      };
    };
    style = ''
      * {
        margin-top: 0;
        margin-bottom: 0;
        padding-top: 0;
        padding-bottom: 0;
        min-height: 0;
        font-family:
          "${config.stylix.fonts.monospace.name}",
          "Symbols Nerd Font";
        font-size: 14px;
      }
      #battery.low:not(.charging),
      #battery.warning:not(.charging),
      #cpu.warning,
      #memory.warning {
        color: ${config.stylix.base16Scheme.base08};
      }
      #battery.critical:not(.charging),
      #temperature.critical,
      #cpu.critical,
      #memory.critical {
        background-color: ${config.stylix.base16Scheme.base08};
        color: ${config.stylix.base16Scheme.base00};
      }
      #workspaces button {
        padding-left: 0;
        padding-right: 5px;
      }
    '';
  };
}
