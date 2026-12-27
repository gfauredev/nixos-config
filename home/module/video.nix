{ pkgs, pkgs-unstable, ... }:
{
  programs = {
    obs-studio.enable = true;
    obs-studio.plugins = with pkgs.obs-studio-plugins; [
      obs-pipewire-audio-capture
      waveform
      # wlrobs
      # advanced-scene-switcher
      # obs-text-pthread
      # obs-markdown
      # obs-source-record
      # obs-replay-source
      # obs-command-source
      # obs-composite-blur
      # obs-vintage-filter
      # obs-scale-to-sound
      # obs-source-switcher
      # obs-plugin-countdown
      # obs-media-controls
      # obs-noise
      # obs-color-monitor
    ];
  };

  home.packages = with pkgs; [
    pkgs-unstable.ffmpeg # media conversion (patched, see mpv in document.nix)
    pkgs-unstable.yt-dlp # download videos from YouTube or other video site
    losslesscut # Swiss army knife of lossless video/audio editing (26.05 uses EOL electron)
    # kdePackages.kdenlive # Free and open source video editor, based on MLT Framework and KDE Frameworks
    # mplayer # Video viewer
    # vlc # Video viewer
    # libsForQt5.kdenlive # simple video editor (works on nvidia)
    # glaxnimate # video editing library used by kdenlive
    # shotcut # video editor
    # flowblade # non linear video editor
    # olive-editor # non linear video editor
  ];
}
