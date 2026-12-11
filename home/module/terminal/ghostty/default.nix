{ pkgs, ... }:
{
  programs.ghostty = {
    enable = true; # See https://ghostty.org/docs/config
    installBatSyntax = true;
    installVimSyntax = true;
    settings = {
      keybind = [
        "alt+t=new_split:down"
        "alt+r=new_split:right"
        "ctrl+shift+t=new_tab"
        "alt+s=goto_split:next"
        "ctrl+shift+s=next_tab"
        "ctrl+shift+w=close_surface"
        "performable:ctrl+c=copy_to_clipboard"
        "performable:ctrl+v=paste_from_clipboard" # Some TUI programs might need to be configured properly to not conflict
        # "ctrl+shift+v=paste_from_clipboard"
      ];
      command = "${pkgs.nushell}/bin/nu";
      # Prevent black-on-black / same-lightness text against pitch-black #000000 background
      minimum-contrast = 3;
      palette = [
        "0=#45475a"
        "8=#6c7086"
      ];
      window-inherit-working-directory = false;
      tab-inherit-working-directory = true;
      split-inherit-working-directory = true;
    };
  };
}
