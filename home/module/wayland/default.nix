{
  pkgs,
  config,
  lib,
  ...
}:
{
  imports = [
    ./hyprland
    ./waybar
  ];

  options.wayland = {
    lock = lib.mkOption {
      type = lib.types.str;
      default = "${pkgs.hyprlock}/bin/hyprlock";
      description = "Screen/session lock command";
    };
    lock-session = lib.mkOption {
      type = lib.types.str;
      default = "${pkgs.systemd}/bin/loginctl lock-session";
      description = "Standard session lock command";
    };
  };

  config = {
    home.packages = with pkgs; [
      # gtk4 # Graphic’s toolkit, gtk-launch desktop entry
      grim # Take screenshots
      hyprpicker # Better color picker
      libnotify # Notifications management
      slurp # Select a screen zone with mouse
      wayland-utils # wayland info
      wl-clipboard # Copy from CLI
      wl-mirror # Mirror wayland output
    ];

    fonts.fontconfig = {
      enable = true;
      defaultFonts = {
        serif = [ config.stylix.fonts.serif.name ];
        sansSerif = [ config.stylix.fonts.sansSerif.name ];
        monospace = [ config.stylix.fonts.monospace.name ];
        emoji = [ config.stylix.fonts.emoji.name ];
      };
    };

    programs = {
      swayimg.enable = true;
      hyprlock = {
        enable = true;
        settings = {
          auth.fingerprint.enabled = true; # Parallel fprintd auth (reacts directly to finger touch)
          # Its default fades capture the screen first: no capture, no permission prompt, no up to 2 s lock delay
          general.disable_screencopy = true;
        };
      };
    };

    home.activation.wayland-dirs = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
      run mkdir --mode=700 --parents ${lib.escapeShellArg "${config.home.sessionVariables.XDG_PICTURES_DIR}/screenshot"}
    '';

    services.hypridle.settings.listener = [
      {
        timeout = 90; # Lock session (blur and dim screen) after 1min 30
        on-timeout = config.wayland.lock-session;
      }
      {
        timeout = 120; # Turn display off after 2 minutes
        on-timeout = "${pkgs.hyprland}/bin/hyprctl dispatch dpms off";
        on-resume = "${pkgs.hyprland}/bin/hyprctl dispatch dpms on";
      }
      {
        timeout = 180; # Put the computer to sleep after 3 minutes
        on-timeout = "${pkgs.systemd}/bin/systemctl suspend";
      }
    ];
  };
}
