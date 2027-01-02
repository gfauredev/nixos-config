{
  pkgs,
  pkgs-unstable,
  config,
  lib,
  ...
}:
let
  inherit (import ../../../lib { inherit lib; }) flakeIgnore readScript;
  inherit (import ./command.nix { inherit pkgs; }) audio;
  restrictedSocket = "wayland-sandbox";
  displayPower = pkgs.writeShellApplication {
    name = "display-power";
    runtimeInputs = [
      pkgs.hyprland
      pkgs.niri
    ];
    text = readScript ./script/display-power.sh;
  };
in
{
  imports = [
    ./hyprland
    ./niri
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
    lidCloseLock = lib.mkOption {
      type = lib.types.package;
      readOnly = true;
      description = "Command locking the session on lid close when no external monitor is plugged";
      default = pkgs.writeShellApplication {
        name = "lid-close-lock";
        runtimeInputs = [
          pkgs.coreutils
          pkgs.jq
          pkgs.playerctl
          pkgs.procps
          pkgs.systemd
        ];
        runtimeEnv = {
          LOCK_CMD = config.wayland.lock;
          LOCK_SESSION_CMD = config.wayland.lock-session;
          PAUSE_MEDIA_CMD = audio.play.pause;
        };
        text = readScript ./script/lid-close-lock.sh;
      };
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
      config.wayland.lidCloseLock # Lock on lid close when no external monitor is plugged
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
      swayimg = {
        enable = true;
        package = pkgs-unstable.swayimg; # Patched FFmpeg, as mpv (see ../document.nix)
      };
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

    # Exported to systemd --user (by UWSM, or niri-session after system/module/script/login-manager.sh reads it) so app.slice /
    # Vicinae apps also receive Wayland/toolkit vars
    xdg.configFile."uwsm/env".text = ''
      export NIXOS_OZONE_WL=1
      export GTK_IM_MODULE=simple
      export QT_QPA_PLATFORMTHEME=qtct
      export QT_STYLE_OVERRIDE=kvantum
      export SANDBOX_WAYLAND_DISPLAY=${restrictedSocket}
    '';

    # Without it, any sandboxed GUI could read the clipboard, click or draw over other windows (on Hyprland too, whose
    # permissions only cover screen & input capture, cursor position and keyboards), and on Niri also capture the screen
    systemd.user.services.wayland-restricted-socket = {
      Unit = {
        Description = "Wayland socket without privileged protocols, for sandboxed apps";
        PartOf = [ "graphical-session.target" ];
        # Once the compositor listens: on Hyprland, UWSM waits for it to export WAYLAND_DISPLAY
        After = [
          "niri.service"
          "wayland-session-waitenv.service"
        ];
        Before = [ "graphical-session.target" ]; # Thus before the apps
      };
      Service = {
        Type = "notify";
        ExecStart = "${
          pkgs.writers.writePython3 "restricted-socket" {
            inherit flakeIgnore;
          } (builtins.readFile ./script/restricted-socket.py)
        } ${restrictedSocket}";
        Restart = "on-failure";
        NoNewPrivileges = true;
        RestrictAddressFamilies = "AF_UNIX";
      };
      Install.WantedBy = [ "graphical-session.target" ];
    };

    services.hypridle = {
      enable = true;
      settings.general = {
        lock_cmd = "${pkgs.procps}/bin/pidof hyprlock || ${config.wayland.lock}";
        unlock_cmd = "${pkgs.procps}/bin/pkill -USR1 hyprlock";
        before_sleep_cmd = "${config.wayland.lock-session}; (${pkgs.coreutils}/bin/timeout 2 ${audio.play.pause} >/dev/null 2>&1 &)";
        after_sleep_cmd = "${lib.getExe displayPower} on";
        inhibit_sleep = 3; # Wait for hyprlock to lock before suspending (Hyprland only, see ./niri for Niri)
        ignore_dbus_inhibit = false;
        ignore_systemd_inhibit = false;
      };
      settings.listener = [
        {
          timeout = 90; # Lock session (blur and dim screen) after 1min 30
          on-timeout = config.wayland.lock-session;
        }
        {
          timeout = 120; # Turn display off after 2 minutes
          on-timeout = "${lib.getExe displayPower} off";
          on-resume = "${lib.getExe displayPower} on";
        }
        {
          timeout = 180; # Put the computer to sleep after 3 minutes
          on-timeout = "${pkgs.systemd}/bin/systemctl suspend";
        }
      ];
    };

    services.hyprpolkitagent.enable = true;

  };
}
