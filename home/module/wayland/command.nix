{ pkgs }: # Commands bound to keys, shared by the compositors
{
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
  pick = "hyprpicker --autocopy"; # Color picker
}
