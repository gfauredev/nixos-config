if [ -z "${WAYLAND_DISPLAY:-}" ] && [ -z "${DISPLAY:-}" ] && [ -z "${IN_UWSM_ENV_PRELOADER:-}" ] && [ -z "${MANAGERPID:-}" ]; then
  case "${XDG_VTNR:-}" in
  1 | 2)
    if command -v uwsm >/dev/null 2>&1; then
      if uwsm check may-start -t 1 -t 2; then
        exec uwsm start hyprland-uwsm.desktop
      fi
    elif command -v start-hyprland >/dev/null 2>&1; then
      exec start-hyprland
    fi
    ;;
  3)
    if command -v niri >/dev/null 2>&1; then
      exec niri --session
    fi
    ;;
  esac
fi
