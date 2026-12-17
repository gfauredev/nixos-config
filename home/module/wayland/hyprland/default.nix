{
  lib,
  pkgs,
  config,
  ...
}:
let
  hlLib = import ./lib.nix { inherit lib config; };
  inherit (hlLib)
    mkBind
    mkBindOpts
    mkExecBind
    mkExecBindOpts
    mkAppExecBind
    mkPopupAppExecBind
    mkGroupMoveBind
    ;
  workspaceSet = import ./workspace.nix { inherit lib pkgs config; };
  pick = "hyprpicker --autocopy"; # Color picker
  timestamp = "$(date +'%Y-%m-%d-%Hh%Mm%S')"; # Current date as string
  audio = {
    speaker = {
      toggle = "wpctl set-mute @DEFAULT_AUDIO_SINK@ toggle";
      raise = "wpctl set-volume @DEFAULT_AUDIO_SINK@ 1%+";
      RAISE = "wpctl set-volume @DEFAULT_AUDIO_SINK@ 5%+";
      lower = "wpctl set-volume @DEFAULT_AUDIO_SINK@ 1%-";
      LOWER = "wpctl set-volume @DEFAULT_AUDIO_SINK@ 5%-";
    };
    mic = {
      toggle = "wpctl set-mute @DEFAULT_AUDIO_SOURCE@ toggle";
      raise = "wpctl set-volume @DEFAULT_AUDIO_SOURCE@ 1%+";
      RAISE = "wpctl set-volume @DEFAULT_AUDIO_SOURCE@ 5%+";
      lower = "wpctl set-volume @DEFAULT_AUDIO_SOURCE@ 1%-";
      LOWER = "wpctl set-volume @DEFAULT_AUDIO_SOURCE@ 5%-";
    };
    play = {
      toggle = "${pkgs.playerctl}/bin/playerctl play-pause";
      pause = "${pkgs.playerctl}/bin/playerctl pause";
      next = "${pkgs.playerctl}/bin/playerctl next";
      previous = "${pkgs.playerctl}/bin/playerctl previous";
    };
  };
  mirror = {
    default = "wl-present mirror"; # Mirror an output or region
    region = "wl-present set-region"; # Change mirrored output or region
    freeze = "wl-present toggle-freeze"; # Freeze mirrored image
  };
  screenshot = rec {
    activeWin = ''$(hyprctl activewindow -j | jq -r '.["title"]' | tr -cd '[:alnum:]._-' | tail -c 48)'';
    activeWs = ''$(hyprctl activeworkspace -j | jq -r '.["name"]' | tr -cd '[:alnum:]._-')'';
    fullscreen = "grim";
    dest-ws = "${config.home.sessionVariables.XDG_PICTURES_DIR}/screenshot/${activeWs}${timestamp}.png";
    dest-zone = "${config.home.sessionVariables.XDG_PICTURES_DIR}/screenshot/${activeWin}${timestamp}.png";
  };
  floatPopup = "[float; center; size 888 420]";
  locked = {
    locked = true;
  };
  repeating = {
    repeating = true;
  };
  repeatingLocked = {
    repeating = true;
    locked = true;
  };
  mouse = {
    mouse = true;
  };
  release = {
    release = true;
  };
  lidCloseLock = pkgs.writeShellApplication {
    name = "lid-close-lock";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.jq
      pkgs.playerctl
      pkgs.procps
      pkgs.systemd
    ];
    text = ''
      drm_dir="''${DRM_CLASS_DIR:-/sys/class/drm}"
      saw_drm=0
      for status_file in "$drm_dir"/card*-*/status; do
        [ -r "$status_file" ] || continue
        saw_drm=1
        conn=$(basename "$(dirname "$status_file")")
        conn="''${conn#card*-}"
        case "$conn" in
        eDP-* | LVDS-* | DSI-* | Writeback-* | Virtual-*) continue ;;
        esac
        if [ "$(cat "$status_file" 2>/dev/null || true)" = "connected" ]; then
          exit 0
        fi
      done
      if [ "$saw_drm" -eq 0 ] && command -v hyprctl >/dev/null 2>&1; then
        ext_count=$(hyprctl monitors -j 2>/dev/null | jq '[.[] | select((.disabled // false | not) and (.name | test("^(eDP|LVDS|DSI|FALLBACK|HEADLESS|NOOP)") | not))] | length' 2>/dev/null || printf '0')
        if [ "''${ext_count:-0}" -gt 0 ]; then
          exit 0
        fi
      fi
      # Lock immediately (bypasses idle/sleep/lid inhibitors); fall back to direct hyprlock if hypridle is inactive
      ${config.wayland.lock-session} || true
      (timeout 2 ${audio.play.pause} >/dev/null 2>&1 &)
      if ! pidof hyprlock >/dev/null 2>&1; then
        (
          sleep 0.25
          if ! pidof hyprlock >/dev/null 2>&1; then
            exec ${config.wayland.lock}
          fi
        ) >/dev/null 2>&1 </dev/null &
      fi
    '';
  };
in
{
  home.packages = with pkgs; [
    jq # Interpret `hyprctl -j` JSON in keybindings
    hyprutils # Hypr ecosystem utilities
    hyprcursor # Modern cursor engine
    lidCloseLock # Lock on lid close when no external monitor is plugged
  ];

  wayland.windowManager.hyprland = {
    enable = true; # See https://wiki.hyprland.org/Configuring
    systemd.enable = false; # Managed by UWSM (programs.hyprland.withUWSM)
    xwayland.enable = true; # Backwards compatibility
    configType = "lua";
    settings =
      let
        _base07 = config.stylix.base16Scheme.base07;
        base07 = "rgb(${builtins.substring 1 (builtins.stringLength _base07) _base07})";
        black = "rgb(000000)"; # Pitch black background for OLED
      in
      {
        # Export Hyprland session/cursor env vars to systemd/D-Bus and register them for UWSM cleanup on exit
        on = [
          {
            _args = [
              "hyprland.start"
              (lib.generators.mkLuaInline ''
                function()
                  hl.exec_cmd([=[if command -v uwsm >/dev/null 2>&1 && [ -n "''${MANAGERPID:-}" ]; then exec uwsm finalize; fi]=])
                end
              '')
            ];
          }
        ];
        # config.debug.disable_logs = false; # Enable logs (performance hit)
        bind = [
          (mkExecBind "SUPER + RETURN" config.term.newWindow "Open terminal emulator")
          (mkAppExecBind "SUPER + CONTROL + RETURN" config.term.alt.cmd "Open alternative terminal emulator")
          (mkBind "SUPER + q" "hl.dsp.window.close()" "Close focused window")
          (mkBind "SUPER + BackSpace" "hl.dsp.window.close()" "Close focused window")
          (mkBind "SUPER + Delete" "hl.dsp.window.close()" "Close focused window")
          (mkExecBind "SUPER + CONTROL + SHIFT + q"
            "if command -v uwsm >/dev/null 2>&1; then exec uwsm stop; else exec hyprctl dispatch exit; fi"
            "Exit Hyprland (user session)"
          )
          (mkExecBind "SUPER + comma" config.wayland.lock-session "Lock session and obfuscate display")
          (mkExecBindOpts locked "SUPER + SHIFT + comma" "${pkgs.systemd}/bin/systemctl suspend"
            "Suspend system (works while locked)"
          )
          (mkExecBind "SUPER + j" mirror.default "Mirror output or region")
          (mkExecBind "SUPER + SHIFT + j" mirror.freeze "Freeze mirrored image")
          (mkExecBind "SUPER + CONTROL + j" mirror.region "Change mirrored output or region")
          (mkExecBindOpts release "SUPER + Super_L" config.launch.all "Default launcher")
          (mkExecBind "SUPER + SPACE" config.launch.app "Application launcher")
          (mkExecBind "Menu" config.launch.all "Open launcher with media key")
          (mkExecBind "XF86MenuKB" config.launch.all "Open launcher with media key")
          (mkExecBind "XF86HomePage" config.launch.all "Open launcher with media key")
          (mkExecBind "XF86Calculator" config.launch.calc "Quick calculator with media key")
          (mkExecBind "XF86Search" config.launch.all "Quick search with media key")
          (mkBind "SUPER + f" ''hl.dsp.window.float({ action = "toggle" })'' "Toggle window floating")
          (mkBind "SUPER + w" "hl.dsp.window.fullscreen()" "Toggle window fullscreen")
          # Focus (Bépo ctsr)
          (mkBind "SUPER + c" ''hl.dsp.focus({ direction = "l" })'' "Focus the window on the left")
          (mkBind "SUPER + t" ''hl.dsp.focus({ direction = "d" })'' "Focus the window below")
          (mkBind "SUPER + s" ''hl.dsp.focus({ direction = "u" })'' "Focus the window above")
          (mkBind "SUPER + r" ''hl.dsp.focus({ direction = "r" })'' "Focus the window on the right")
          # Move (divides own group width/height when exiting a multi-window group)
          (mkGroupMoveBind "SUPER + SHIFT + c" "l" "Move focused window to the left")
          (mkGroupMoveBind "SUPER + SHIFT + t" "d" "Move focused window below")
          (mkGroupMoveBind "SUPER + SHIFT + s" "u" "Move focused window above")
          (mkGroupMoveBind "SUPER + SHIFT + r" "r" "Move focused window to the right")
          # Swap
          (mkBind "SUPER + CONTROL + SHIFT + c" ''hl.dsp.window.swap({ direction = "l" })''
            "Swap focused window with the left"
          )
          (mkBind "SUPER + CONTROL + SHIFT + t" ''hl.dsp.window.swap({ direction = "d" })''
            "Swap focused window with the one below"
          )
          (mkBind "SUPER + CONTROL + SHIFT + s" ''hl.dsp.window.swap({ direction = "u" })''
            "Swap focused window with the one above"
          )
          (mkBind "SUPER + CONTROL + SHIFT + r" ''hl.dsp.window.swap({ direction = "r" })''
            "Swap focused window with the right"
          )
          # Groups
          (mkBind "SUPER + g" ''
            function()
              local function get(o, k)
                local ok, v = pcall(function() return o[k] end)
                if ok then return v end
              end
              local aw = hl.get_active_window()
              local g = aw and get(aw, "group")
              local size = 0
              if g then
                local s, ws = get(g, "size"), get(g, "windows")
                if type(s) == "number" then size = s
                elseif type(ws) == "table" then size = #ws
                else size = 2 end -- Grouped but size unknown: cycle
              end
              if size > 1 then
                hl.dispatch(hl.dsp.group.next())
              else
                hl.dispatch(hl.dsp.group.toggle())
              end
            end
          '' "Toggle group or focus next window in group if there’s one")
          (mkBind "SUPER + CONTROL + g" "hl.dsp.group.toggle()" "Toggle grouping")
          (mkBind "SUPER + SHIFT + g" "hl.dsp.group.next()" "Focus next window in group")
          (mkBind "SUPER + CONTROL + SHIFT + g" "hl.dsp.group.prev()" "Focus previous window in group")
          # Screenshots & Color Picker
          (mkExecBind "Print" ''g=$(slurp) && grim -g "$g" "${screenshot.dest-zone}"''
            "Take a zoned screenshot"
          )
          (mkExecBind "CONTROL + Print" ''g=$(slurp) && grim -g "$g" - | wl-copy''
            "Copy screen zone to clipboard"
          )
          (mkExecBind "SHIFT + Print" ''${screenshot.fullscreen} "${screenshot.dest-ws}"'' "Full screenshot")
          (mkExecBind "SUPER + k" pick "Pick a color anywhere on the screen")
          # Audio / Bluetooth popups
          (mkPopupAppExecBind floatPopup "XF86AudioMedia" config.launch.mix "Open audio mixer")
          (mkPopupAppExecBind floatPopup "XF86Tools" config.launch.mix "Open audio mixer")
          (mkPopupAppExecBind floatPopup "F20" "${config.term.cmd} ${config.term.exec} bluetoothctl"
            "Open bluetooth manager"
          )
          (mkPopupAppExecBind floatPopup "F22" "${config.term.cmd} ${config.term.exec} bluetoothctl"
            "Open bluetooth manager"
          )
          (mkPopupAppExecBind floatPopup "F21" "qpwgraph" "Open PipeWire graph")
          (mkPopupAppExecBind floatPopup "F23" "qpwgraph" "Open PipeWire graph")
          # Resize
          (mkBindOpts repeating "SUPER + CONTROL + c"
            "hl.dsp.window.resize({ x = -10, y = 0, relative = true })"
            "Resize floating window left"
          )
          (mkBindOpts repeating "SUPER + CONTROL + t"
            "hl.dsp.window.resize({ x = 0, y = 10, relative = true })"
            "Resize floating window down"
          )
          (mkBindOpts repeating "SUPER + CONTROL + s"
            "hl.dsp.window.resize({ x = 0, y = -10, relative = true })"
            "Resize floating window up"
          )
          (mkBindOpts repeating "SUPER + CONTROL + r"
            "hl.dsp.window.resize({ x = 10, y = 0, relative = true })"
            "Resize floating window right"
          )
          # Media & Volume (work when locked)
          (mkExecBindOpts locked "XF86AudioMute" audio.speaker.toggle "Mute default speaker")
          (mkExecBindOpts locked "XF86AudioMicMute" audio.mic.toggle "Mute default microphone")
          (mkExecBindOpts locked "XF86AudioPlay" audio.play.toggle "Toggle media playing")
          (mkExecBindOpts locked "XF86AudioPause" audio.play.toggle "Toggle media playing")
          (mkExecBindOpts locked "XF86AudioNext" audio.play.next "Skip to next media")
          (mkExecBindOpts locked "XF86AudioPrev" audio.play.previous "Revert to previous media")
          (mkExecBindOpts repeatingLocked "XF86AudioRaiseVolume" audio.speaker.RAISE
            "Increase strongly default speaker volume"
          )
          (mkExecBindOpts repeatingLocked "F14" audio.speaker.raise "Increase default speaker volume")
          (mkExecBindOpts repeatingLocked "F16" audio.mic.RAISE "Increase strongly default microphone volume")
          (mkExecBindOpts repeatingLocked "F18" audio.mic.raise "Increase default microphone volume")
          (mkExecBindOpts repeatingLocked "XF86AudioLowerVolume" audio.speaker.LOWER
            "Reduce strongly default speaker volume"
          )
          (mkExecBindOpts repeatingLocked "F15" audio.speaker.lower "Reduce default speaker volume")
          (mkExecBindOpts repeatingLocked "F17" audio.mic.LOWER "Reduce strongly default microphone volume")
          (mkExecBindOpts repeatingLocked "F19" audio.mic.lower "Reduce default microphone volume")
          # Laptop lid switch (always locks when undocked, even with active idle/sleep inhibitors)
          (mkExecBindOpts locked "switch:on:Lid Switch" (lib.getExe lidCloseLock)
            "Lock session on lid close when no external monitor is plugged"
          )
          # Mouse
          (mkBindOpts mouse "SUPER + mouse:272" "hl.dsp.window.drag()" "Drag window with mouse (left click)")
          (mkBindOpts mouse "SUPER + mouse:273" "hl.dsp.window.resize()"
            "Resize window with mouse (right click)"
          )
        ]
        ++ (hlLib.genBinds "SUPER" workspaceSet);
        monitor = lib.mkDefault [
          {
            output = "";
            mode = "preferred";
            position = "auto";
            scale = 1;
          }
        ];
        config = {
          xwayland.force_zero_scaling = true;
          input = {
            kb_layout = "fr,us";
            kb_variant = "bepo_afnor,";
            kb_options = "grp:alt_altgr_toggle"; # ctrls_toggle alt_shift_toggle shifts_toggle alts_toggle
            repeat_delay = 190;
            repeat_rate = 50;
            follow_mouse = 1;
            sensitivity = 0;
            touchpad.natural_scroll = true;
            tablet.output = "current";
          };
          general = {
            gaps_in = 0; # Keep only borders, spare screen surface
            gaps_out = 0; # Keep only borders, spare screen surface
            border_size = 2; # Keep only borders, spare screen surface
            layout = "dwindle"; # Default new window placement algorithm
            "col.inactive_border" = lib.mkForce black; # Low-cost gaps
          };
          cursor = {
            no_hardware_cursors = false;
            inactive_timeout = 1;
            enable_hyprcursor = true;
            hide_on_key_press = true;
            hide_on_touch = true;
          };
          dwindle.preserve_split = true; # you probably want this
          group = {
            groupbar.enabled = false; # Don’t eat my screen space
            "col.border_active" = lib.mkForce base07; # Stylix
            "col.border_inactive" = lib.mkForce black; # Low-cost gaps
          };
          decoration = {
            rounding = 6;
            blur.enabled = lib.mkDefault false; # Save power
            shadow.enabled = false; # Save power
          };
          animations.enabled = lib.mkDefault false; # Save power
          misc.background_color = lib.mkForce "0x000000"; # Stylix
          # Ask before screencopy, cursor position & input capture by any client not allowed below (keyboards allowed)
          ecosystem.enforce_permissions = true;
        };
        # Matched against the client's real executable (/proc/PID/exe): exact store paths, wrappers included
        # Types (Hyprland 0.57): screencopy, cursorpos, plugin, keyboard, input-capture (the clipboard isn't gated)
        permission =
          let
            # `path` is relative to the package (bin/… or libexec/…); makeWrapper's .X-wrapped is the real exe
            allow = type: pkg: path: {
              binary =
                let
                  dir = builtins.dirOf path;
                  name = builtins.baseNameOf path;
                in
                "${lib.escapeRegex "${pkg}/${dir}"}/\\.?${lib.escapeRegex name}(-wrapped)?";
              inherit type;
              mode = "allow";
            };
            portal = config.wayland.windowManager.hyprland.portalPackage;
          in
          [
            (allow "screencopy" pkgs.grim "bin/grim")
            (allow "cursorpos" pkgs.grim "bin/grim") # grim -c
            (allow "screencopy" pkgs.hyprpicker "bin/hyprpicker")
            (allow "screencopy" pkgs.wl-mirror "bin/wl-mirror")
            # Screen sharing goes through the portal (per-share picker), never through the app itself
            (allow "screencopy" portal "libexec/xdg-desktop-portal-hyprland")
            (allow "cursorpos" portal "libexec/xdg-desktop-portal-hyprland") # Shared screens show the cursor
            (allow "screencopy" portal "bin/hyprland-share-picker") # Previews of the screens to share
          ];
        window_rule = [
          {
            match = {
              float = false;
              workspace = "w[t1]";
            };
            border_size = 0; # No border for single tiled
          }
          {
            # Browsers (web app windows included) may focus themselves on request, e.g. when Vicinae switches tabs
            # through its browser extension; Hyprland still ignores requests not backed by the window's recent input
            match.class = "(?i)(firefox|chromium|chrome-).*";
            focus_on_activate = true;
          }
          {
            match.workspace = "name:dpp";
            idle_inhibit = "fullscreen"; # Inhibit while presenting
          }
          {
            match.workspace = "name:hdm";
            idle_inhibit = "fullscreen"; # Inhibit while presenting
          }
          {
            match.workspace = "name:int";
            idle_inhibit = "fullscreen"; # Inhibit while presenting
          }
        ];
      };
  };

  # Exported to systemd --user by UWSM so app.slice / Vicinae apps also receive Wayland/toolkit vars
  xdg.configFile."uwsm/env".text = ''
    export NIXOS_OZONE_WL=1
    export GTK_IM_MODULE=simple
    export QT_QPA_PLATFORMTHEME=qtct
    export QT_STYLE_OVERRIDE=kvantum
  '';

  services.hypridle = {
    enable = true;
    settings.general = {
      lock_cmd = "${pkgs.procps}/bin/pidof hyprlock || ${config.wayland.lock}";
      unlock_cmd = "${pkgs.procps}/bin/pkill -USR1 hyprlock";
      before_sleep_cmd = "${config.wayland.lock-session}; (${pkgs.coreutils}/bin/timeout 2 ${audio.play.pause} >/dev/null 2>&1 &)";
      after_sleep_cmd = "${pkgs.hyprland}/bin/hyprctl dispatch dpms on";
      inhibit_sleep = 3; # Wait for hyprlock to lock before suspending
      ignore_dbus_inhibit = false;
      ignore_systemd_inhibit = false;
    };
  };

  services.hyprpolkitagent.enable = true;
}
