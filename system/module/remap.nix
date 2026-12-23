_: {
  services = {
    keyd.enable = false; # Replaced by kanata below
    input-remapper.enable = false; # Easy remap input device buttons (Python)
    evdevremapkeys.enable = false; # Daemon remap events input devices (Python)
    # Modern advanced keyboard remapping, see https://github.com/jtroo/kanata/blob/main/docs/config.adoc
    kanata = {
      enable = true;
      keyboards.default = {
        extraDefCfg = ''
          process-unmapped-keys yes
          linux-device-detect-mode keyboard-only
          ;; Never grab ACPI buttons/switches so systemd-logind handles power/lid events directly
          linux-dev-names-exclude (
            "Power Button"
            "Sleep Button"
            "Lid Switch"
            "Video Bus"
            "Intel HID events"
            "Intel HID 5 button array"
            "PC Speaker"
          )
        '';
        config = ''
          ;; Linux evdev codes lacking built-in Kanata key names
          (deflocalkeys-linux
            config  171
            micmute 248
          )

          (defsrc)

          (defalias
            ;; Capslock: hold (or chord) = Left Control; single tap = Esc; double tap = Caps Lock toggle
            caps-td  (tap-dance 150 (esc caps))
            caps-mod (tap-hold-press 0 150 @caps-td lctl)

            ;; Space:
            ;; - press < 150ms, release: type space
            ;; - press > 150ms, release: noop (layer-while-held exits with no output)
            ;; - press space + symbol: use helixmode binding immediately (tap-hold-press)
            ;; - press symbol, < 300ms, press space: type space immediately (require-prior-idle 300)
            ;;   While typing, space must never wait: a waiting tap-hold queues the other keys' events,
            ;;   so a space→letter roll turns the letter into a Helix motion (eaten/selected characters)
            ;;   and a delayed release of the previous letter exceeds Hyprland repeat_delay (doubled ones)
            spc-mod  (tap-hold-press 0 150 spc (layer-while-held helixmode) (require-prior-idle 300))

            ;; Helix-like motions (adapted to BÉPO keyboard layout; physical QWERTY scancodes)
            ;; With Shift: j/k emit unshifted PageDown/PageUp; q/f/[/] select to line start/end
            hm-j     (fork down (unshift pgdn) (lsft rsft))
            hm-k     (fork up   (unshift pgup) (lsft rsft))
            hm-q     (fork (macro left C-S-left) S-home (lsft rsft))
            hm-f     (fork (macro right C-S-right) S-end (lsft rsft))
            hm-rbrc  (fork (macro right C-S-right) S-end (lsft rsft))
            ;; Select forward until next letter preceded by space (Helix `w`-like motion)
            hm-lbrc  (fork (macro right C-S-right C-S-right C-S-left) S-end (lsft rsft))
            ;; One-shot GO TO mode (one-shot-release preserves Shift held before the target key)
            hm-goto  (one-shot-release 2000 (layer-while-held goto))

            ;; Media/function keys with Ctrl, Shift, and Ctrl+Shift (unmodded for Hyprland bindings)
            m-mute   (switch
                       ((or lctl rctl lsft rsft)) (unmod micmute) break
                       () mute break)
            m-volu   (switch
                       ((and (or lctl rctl) (or lsft rsft))) (unmod f18) break
                       ((or lctl rctl)) (unmod f14) break
                       ((or lsft rsft)) (unmod f16) break
                       () volu break)
            m-vold   (switch
                       ((and (or lctl rctl) (or lsft rsft))) (unmod f19) break
                       ((or lctl rctl)) (unmod f15) break
                       ((or lsft rsft)) (unmod f17) break
                       () vold break)
            m-media  (switch
                       ((or lctl rctl)) (unmod f21) break
                       ((or lsft rsft)) (unmod f20) break
                       () media break)
            m-config (switch
                       ((or lctl rctl)) (unmod f23) break
                       ((or lsft rsft)) (unmod f22) break
                       () config break)
          )

          (deflayermap (base)
            caps   @caps-mod
            spc    @spc-mod
            mute   @m-mute
            volu   @m-volu
            vold   @m-vold
            media  @m-media
            config @m-config
          )

          ;; Hold Space (>150ms or chorded with a key) to activate Helix mode
          (deflayermap (helixmode)
            h    left
            j    @hm-j
            k    @hm-k
            l    right
            q    @hm-q
            f    @hm-f
            rbrc @hm-rbrc
            lbrc @hm-lbrc
            ,    @hm-goto
            ret  menu
            /    C-f
            d    left
            a    right
          )

          ;; One-shot GO TO mode (triggered by Space + `,` i.e. BÉPO `g`; Shift extends selection)
          (deflayermap (goto)
            h    home
            l    end
            ,    C-home
            f    C-end
            d    left
            a    right
            caps XX
            esc  XX
            spc  XX
          )
        '';
      };
    };
  };
  # Key releases delayed by CPU load or swapped out memory make apps repeat the key: like keyd does by itself
  # (SCHED_FIFO 49 & mlockall), run before any normal task and stay in RAM. On Linux, Kanata does neither
  systemd.services.kanata-default.serviceConfig = {
    CPUSchedulingPolicy = "fifo";
    CPUSchedulingPriority = 49; # Below threaded IRQ handlers (50)
    MemorySwapMax = 0;
    # Started before the evdev kernel module is loaded, Kanata exits ("devnode is not found") and would stay dead
    Restart = "on-failure";
    RestartSec = 3; # Never reaches the start rate limit (5 in 10s)
  };
}
