{ pkgs, ... }:
{
  services = {
    keyd.enable = true; # A key remapping daemon for Linux, see man keyd(1)
    kanata.enable = false; # Modern advanced keyboard remapping, see https://github.com/jtroo/kanata/tree/main/docs TEST
    input-remapper.enable = false; # Easy remap input device buttons (Python)
    evdevremapkeys.enable = false; # Daemon remap events input devices (Python)
    keyd = {
      keyboards = {
        default = {
          ids = [ "*" ];
          settings =
            let
              motionSelect = {
                # Helix-like motions (adapted to BÉPO keyboard layout)
                h = "left";
                j = "down";
                k = "up";
                l = "right";
                q = "macro(left C-S-left)"; # Select backward until space
                f = "macro(right C-S-right)"; # Select forward until space
                "]" = "macro(right C-S-right)"; # Select forward until space
              };
              control = {
                # Control shortcuts
                "," = "oneshot(goto)"; # GO TO mode (g)
                enter = "menu";
                "/" = "C-f"; # Search
                d = "left"; # "insert" (deselects)
                a = "right"; # "append" (deselects)
              };
              exit = {
                # Exit this mode
                d = "macro(left clear())"; # "insert" (deselects)
                a = "macro(right clear())"; # "append" (deselects)
                capslock = "clear()"; # Leave helix like mode (the default)
                esc = "clear()"; # Leave helix like mode (the default)
                space = "clear()"; # Leave helix like mode (the default)
              };
              plane-mode = "${pkgs.util-linux}/bin/rfkill toggle all"; # Disable every wireless
            in
            {
              # global.layer_indicator = 1; # Turn on capslock led when layer
              main = {
                capslock = "overload(control, esc)";
                space = "overloadi(space, overloadt2(helixmode, space, 150), 35)";
                rfkill = "command(${plane-mode})";
              };
              # Capslock within 80ms of previous capslock enables Helix mode
              helixmode = motionSelect // control;
              goto = {
                h = "home"; # Go to the line’s beginning
                l = "end"; # Go to the line’s end
                "," = "C-home"; # Go to the document’s beginning (g)
                f = "C-end"; # Go to the document’s end (e)
              }
              // exit;
              "meta+shift" = {
                "g" = "command(${pkgs.systemd}/bin/systemctl suspend)";
              };
              control = {
                mute = "micmute";
                volumeup = "f14";
                volumedown = "f15";
                media = "f21";
                config = "f23";
              };
              shift = {
                mute = "micmute";
                volumeup = "f16";
                volumedown = "f17";
                media = "f20";
                config = "f22";
              };
            };
          extraConfig = ''
            [control+shift]
            volumeup=f18
            volumedown=f19

            [helixmode+shift]
            q=S-home
            h=S-left
            j=pagedown
            k=pageup
            l=S-right
            f=S-end
            ]=S-end

            [goto+shift]
            h=S-home
            l=S-end
            ,=C-S-home
            f=C-S-end
          '';
        };
      };
    };
  };
}
