{
  lib,
  pkgs,
  config,
  ...
}: # Scrollable tiling compositor, on the third TTY (system/module/script/login-manager.sh), with Hyprland's keys
let
  inherit (import ../../../../lib { inherit lib; }) readScript;
  inherit (import ../command.nix { inherit pkgs; }) audio mirror pick;
  workspaces = import ../hyprland/workspace.nix { inherit pkgs config; };
  colors = config.stylix.base16Scheme;
  black = "#000000"; # Pitch black background for OLED
  screenshotDir = "${config.home.sessionVariables.XDG_PICTURES_DIR}/screenshot";
  restrictedSocket = "wayland-sandbox";

  # Monitor each workspace is tied to, if any
  monitorOf =
    ws: config.wayland.windowManager.niri.workspaceMonitors.${ws.name} or ws.monitor or null;
  # Sorted by key, except that the first one is focused at startup: the internal monitor's, as on Hyprland
  workspaceList = [
    workspaces.i
  ]
  ++ builtins.filter (ws: ws.name != workspaces.i.name) (lib.unique (lib.attrValues workspaces));

  workspaceKey = pkgs.writeShellApplication {
    name = "niri-workspace";
    runtimeInputs = [
      pkgs.jq
      config.wayland.windowManager.niri.package
    ];
    runtimeEnv = {
      LAUNCHER = config.launch.app;
      PINNED = lib.concatMapStringsSep " " (ws: ws.name) (
        builtins.filter (ws: monitorOf ws != null) workspaceList
      );
    };
    text = readScript ./script/workspace.sh;
  };
  waitLocked = pkgs.writeShellApplication {
    name = "wait-locked";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.systemd
    ];
    text = readScript ./script/wait-locked.sh;
  };

  # Binds: Niri repeats them by default, Hyprland doesn't
  bindWith =
    props: title: action:
    {
      _props = {
        repeat = false;
        hotkey-overlay-title = title; # null hides it from the overlay
      }
      // props;
    }
    // action;
  bind = bindWith { };
  run = cmd: { spawn = lib.splitString " " cmd; }; # Simple commands only, no quoting
  sh = cmd: { spawn-sh = cmd; };
  act = name: { ${name} = { }; };
  locked.allow-when-locked = true;
  repeating.repeat = true;
  media = cmd: bindWith locked null (run cmd);
  volume = cmd: bindWith (locked // repeating) null (run cmd);
  # A title is what Niri can match to float a terminal popup (see window-rule)
  terminalPopup = cmd: run "${config.term.cmd} --title=${cmd} ${config.term.exec} ${cmd}";

  workspaceBinds = lib.concatMapAttrs (
    key: ws:
    let
      call = args: { spawn = [ (lib.getExe workspaceKey) ] ++ args; };
      default = config.launch.app;
    in
    {
      "Super+${key}" =
        bind (if lib.hasPrefix "XF86" key then null else "Workspace ${ws.name}, or launch its app")
          (call [
            "focus"
            ws.name
            (ws.empty or default)
            (ws.already or default)
          ]);
      "Super+Shift+${key}" = bind null (call [
        "move"
        ws.name
      ]);
    }
  ) workspaces;

  windowRule = matches: rules: {
    window-rule._children = map (match: { match._props = match; }) matches ++ [ rules ];
  };
in
{
  options.wayland.windowManager.niri.workspaceMonitors = lib.mkOption {
    type = lib.types.attrsOf lib.types.str;
    default = { };
    example.dpp = "Some Company CoolMonitor 1234";
    description = "Monitors the workspaces are tied to by name, over the ones of ../hyprland/workspace.nix";
  };

  config = {
    wayland.windowManager.niri = {
      enable = true; # See https://niri-wm.github.io/niri/Configuration%3A-Introduction.html
      # Units & portal come from NixOS (system/module/pc.nix): Home Manager would restart a changed niri.service on
      # activation, closing the session
      systemd.enable = false;
      portalPackage = null;
      settings = {
        input = {
          keyboard = {
            xkb = {
              layout = "fr,us";
              variant = "bepo_afnor,";
              options = config.wayland.windowManager.hyprland.settings.config.input.kb_options;
            };
            repeat-delay = 250;
            repeat-rate = 50;
          };
          touchpad = {
            tap = { };
            natural-scroll = { };
          };
          tablet.map-to-focused-output = { };
          focus-follows-mouse._props.max-scroll-amount = "0%"; # Never scroll the view because the mouse moved
          disable-power-key-handling = { }; # Done by logind (system/module/pc.nix)
        };
        cursor = {
          xcursor-theme = config.stylix.cursor.name;
          xcursor-size = config.stylix.cursor.size;
          hide-when-typing = { };
          hide-after-inactive-ms = 1000;
        };
        layout = {
          gaps = 0; # Keep only borders, spare screen surface
          background-color = black;
          default-column-width.proportion = 1.0; # A lone window fills the (small) screen, as on Hyprland
          preset-column-widths._children = [
            { proportion = 0.33333; }
            { proportion = 0.5; }
            { proportion = 0.66667; }
            { proportion = 1.0; }
          ];
          always-center-single-column = { };
          focus-ring.off = { };
          border = {
            on = { };
            width = 2;
            active-color = colors.base07;
            inactive-color = black; # Low-cost gaps
            urgent-color = colors.base08;
          };
          tab-indicator = {
            hide-when-single-tab = { };
            place-within-column = { }; # There are no gaps to show it in
            gap = 0;
            width = 2;
            active-color = colors.base07;
            inactive-color = colors.base03;
          };
        };
        overview.backdrop-color = black;
        animations.off = { }; # Save power
        prefer-no-csd = { };
        screenshot-path = "${screenshotDir}/%Y-%m-%d-%Hh%Mm%S.png";
        xwayland-satellite.path = lib.getExe config.wayland.windowManager.niri.xwaylandSatellitePackage;
        hotkey-overlay = {
          skip-at-startup = { };
          hide-not-bound = { };
        };
        # Laptop lid switch (always locks when undocked, even with active idle/sleep inhibitors)
        switch-events.lid-close.spawn = [ (lib.getExe config.wayland.lidCloseLock) ];

        binds = {
          "Super+F1" = bind null (act "show-hotkey-overlay");
          "Super+Return" = bind "Terminal emulator" (run config.term.newWindow);
          "Super+Ctrl+Return" = bind null (run config.term.alt.cmd);
          "Super+q" = bind null (act "close-window");
          "Super+BackSpace" = bind null (act "close-window");
          "Super+Delete" = bind null (act "close-window");
          "Super+Ctrl+Shift+q" = bind null { quit._props.skip-confirmation = true; };
          "Super+comma" = bind "Lock the session" (run config.wayland.lock-session);
          "Super+Shift+comma" = bindWith locked "Suspend" (run "${pkgs.systemd}/bin/systemctl suspend");
          "Super+j" = bind "Mirror an output or region" (run mirror.default);
          "Super+Shift+j" = bind null (run mirror.freeze);
          "Super+Ctrl+j" = bind null (run mirror.region);
          # Launchers (Niri can’t bind Super alone)
          "Super+space" = bind "Application launcher" (run config.launch.app);
          "Super+Shift+space" = bind "Launcher" (run config.launch.all);
          "Menu" = bind null (run config.launch.all);
          "XF86MenuKB" = bind null (run config.launch.all);
          "XF86HomePage" = bind null (run config.launch.all);
          "XF86Search" = bind null (run config.launch.all);
          "XF86Calculator" = bind null (run config.launch.calc);
          "Super+f" = bind null (act "toggle-window-floating");
          "Super+w" = bind null (act "fullscreen-window");
          # Focus (Bépo ctsr)
          "Super+c" = bind null (act "focus-column-or-monitor-left");
          "Super+t" = bind null (act "focus-window-or-monitor-down");
          "Super+s" = bind null (act "focus-window-or-monitor-up");
          "Super+r" = bind null (act "focus-column-or-monitor-right");
          # Move
          "Super+Shift+c" = bind null (act "move-column-left-or-to-monitor-left");
          "Super+Shift+t" = bind null (act "move-window-down");
          "Super+Shift+s" = bind null (act "move-window-up");
          "Super+Shift+r" = bind null (act "move-column-right-or-to-monitor-right");
          # Hyprland swaps windows here, which moving columns already does: stack into & out of columns instead
          "Super+Ctrl+Shift+c" = bind "Stack into or out of the left column" (
            act "consume-or-expel-window-left"
          );
          "Super+Ctrl+Shift+r" = bind "Stack into or out of the right column" (
            act "consume-or-expel-window-right"
          );
          "Super+Ctrl+Shift+t" = bind null (act "move-window-to-monitor-down");
          "Super+Ctrl+Shift+s" = bind null (act "move-window-to-monitor-up");
          # Groups are tabbed columns
          "Super+g" = bind "Toggle column tabs" (act "toggle-column-tabbed-display");
          "Super+Ctrl+g" = bind null (act "toggle-column-tabbed-display");
          "Super+Shift+g" = bind null (act "focus-window-down-or-top");
          "Super+Ctrl+Shift+g" = bind null (act "focus-window-up-or-bottom");
          # Widths & overview, only on Niri
          "Super+u" = bind "Next column width" (act "switch-preset-column-width");
          "Super+Shift+u" = bind null (act "switch-preset-column-width-back");
          "Super+y" = bind "Overview" (act "toggle-overview");
          # Screenshots & Color Picker
          "Print" = bind null { screenshot._props.show-pointer = false; }; # Also copied
          "Ctrl+Print" = bind "Copy a screen zone" (sh ''g=$(slurp) && grim -g "$g" - | wl-copy'');
          "Shift+Print" = bind null { screenshot-screen._props.show-pointer = false; };
          "Super+k" = bind "Pick a color" (run pick);
          # Audio / Bluetooth popups
          "XF86AudioMedia" = bind null (run config.launch.mix);
          "XF86Tools" = bind null (run config.launch.mix);
          "F20" = bind null (terminalPopup "bluetoothctl");
          "F22" = bind null (terminalPopup "bluetoothctl");
          "F21" = bind null (run "qpwgraph");
          "F23" = bind null (run "qpwgraph");
          # Resize
          "Super+Ctrl+c" = bindWith repeating null { set-column-width = "-10"; };
          "Super+Ctrl+t" = bindWith repeating null { set-window-height = "+10"; };
          "Super+Ctrl+s" = bindWith repeating null { set-window-height = "-10"; };
          "Super+Ctrl+r" = bindWith repeating null { set-column-width = "+10"; };
          # Media & Volume (work when locked)
          "XF86AudioMute" = media audio.speaker.toggle;
          "XF86AudioMicMute" = media audio.mic.toggle;
          "XF86AudioPlay" = media audio.play.toggle;
          "XF86AudioPause" = media audio.play.toggle;
          "XF86AudioNext" = media audio.play.next;
          "XF86AudioPrev" = media audio.play.previous;
          "XF86AudioRaiseVolume" = volume audio.speaker.RAISE;
          "F14" = volume audio.speaker.raise;
          "F16" = volume audio.mic.RAISE;
          "F18" = volume audio.mic.raise;
          "XF86AudioLowerVolume" = volume audio.speaker.LOWER;
          "F15" = volume audio.speaker.lower;
          "F17" = volume audio.mic.LOWER;
          "F19" = volume audio.mic.lower;
        }
        // workspaceBinds; # Dragging & resizing with Super + mouse buttons is built in

        _children =
          map (ws: {
            workspace = {
              _args = [ ws.name ];
            }
            // lib.optionalAttrs (monitorOf ws != null) { open-on-output = monitorOf ws; };
          }) workspaceList
          ++ [
            (windowRule [ ] {
              geometry-corner-radius = 6;
              clip-to-geometry = true;
            })
            (windowRule
              [
                { app-id = "^com\\.saivert\\.pwvucontrol$"; }
                { app-id = "^org\\.rncbc\\.qpwgraph$"; }
                { title = "^bluetoothctl$"; }
              ]
              {
                open-floating = true;
                default-column-width.fixed = 888;
                default-window-height.fixed = 420;
              }
            )
            (windowRule [
              {
                app-id = "(?i)firefox$";
                title = "^Picture-in-Picture$";
              }
            ] { open-floating = true; })
          ];
      };
    };

    # Read before niri-session (system/module/script/login-manager.sh), which exports them to systemd --user
    xdg.configFile."uwsm/env-niri".text = ''
      export XCURSOR_THEME=${lib.escapeShellArg config.stylix.cursor.name}
      export XCURSOR_SIZE=${toString config.stylix.cursor.size}
      export SANDBOX_WAYLAND_DISPLAY=${restrictedSocket}
    '';
    # Hyprland restricts clients itself (ecosystem.enforce_permissions): forget the socket of a former Niri session
    xdg.configFile."uwsm/env-hyprland".text = ''
      export SANDBOX_WAYLAND_DISPLAY=
    '';

    systemd.user.services = {
      # Niri has no permission rules: without it, any sandboxed GUI could capture the screen or type into other windows
      wayland-restricted-socket = {
        Unit = {
          Description = "Wayland socket without privileged protocols, for sandboxed apps";
          PartOf = [ "niri.service" ];
          After = [ "niri.service" ];
          Before = [ "graphical-session.target" ];
        };
        Service = {
          Type = "notify";
          ExecStart = "${
            pkgs.writers.writePython3 "restricted-socket" {
              flakeIgnore = [ "E501" ]; # Long lines
            } (builtins.readFile ./script/restricted-socket.py)
          } ${restrictedSocket}";
          Restart = "on-failure";
          NoNewPrivileges = true;
          RestrictAddressFamilies = "AF_UNIX";
        };
        Install.WantedBy = [ "niri.service" ];
      };
      # Hypridle locks before sleep, but can only delay it until the screen is locked on Hyprland (it needs
      # hyprland-lock-notify-v1): without this, the unlocked screen could show on resume
      niri-lock-before-sleep = {
        Unit = {
          Description = "Delay sleep until the Niri session is locked";
          PartOf = [ "niri.service" ];
          After = [ "niri.service" ];
        };
        Service = {
          ExecStart = "${lib.getExe pkgs.swayidle} -w before-sleep ${lib.getExe waitLocked}";
          Environment = "PATH=${lib.makeBinPath [ pkgs.dash ]}"; # swayidle runs commands with sh
          Restart = "on-failure";
        };
        Install.WantedBy = [ "niri.service" ];
      };
    };
  };
}
