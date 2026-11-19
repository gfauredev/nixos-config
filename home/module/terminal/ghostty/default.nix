{ lib, pkgs, ... }:
{
  programs.ghostty.enable = true; # See https://ghostty.org/docs/config
  programs.ghostty = {
    installBatSyntax = true;
    installVimSyntax = true;
  };
  programs.ghostty.settings = {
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
    background-opacity = ".8"; # TODO with Stylix
    background = lib.mkForce "#000000"; # TODO with Stylix
    window-inherit-working-directory = false;
    tab-inherit-working-directory = true;
    split-inherit-working-directory = true;
  };
}
