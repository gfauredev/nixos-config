if [ -z "${WAYLAND_DISPLAY:-}" ] && [ -z "${DISPLAY:-}" ] && [ -z "${IN_UWSM_ENV_PRELOADER:-}" ] && [ -z "${MANAGERPID:-}" ]; then
  case "${XDG_VTNR:-}" in
  1 | 2)
    if command -v uwsm >/dev/null 2>&1; then
      if uwsm check may-start 1 2; then
        exec uwsm start hyprland-uwsm.desktop
      fi
    elif command -v start-hyprland >/dev/null 2>&1; then
      exec start-hyprland
    fi
    ;;
  3)
    # Without UWSM, which hides XDG_SESSION_ID (Niri then can't tell logind that the session is locked): niri-session
    # does the same work. -l: this already is a login shell, and starting another one would come back here
    if command -v niri-session >/dev/null 2>&1; then
      if ! command -v uwsm >/dev/null 2>&1 || uwsm check may-start 3; then # Not along another graphical session
        for env in "${XDG_CONFIG_HOME:-$HOME/.config}/uwsm/env" "${XDG_CONFIG_HOME:-$HOME/.config}/uwsm/env-niri"; do
          if [ -r "$env" ]; then
            # shellcheck source=/dev/null
            . "$env"
          fi
        done
        exec niri-session -l
      fi
    fi
    ;;
  esac
fi
