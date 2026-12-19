{
  lib,
  c,
  check,
  isLive,
  ...
}: # Interactive session behaviour: power key, keyboard remapping, lid locking and shell completions
let
  login = c.services.logind.settings.Login;
in
lib.optionals (!isLive) (
  lib.optionals (c.services.pipewire.enable && c.services.pipewire.pulse.enable) (
    check
      (
        (c.services.pipewire.extraConfig.pipewire-pulse."60-no-module-loading"."pulse.properties"."pulse.allow-module-loading"
          or true
        ) == false
      )
      "pipewire-pulse must refuse module loading: sandboxed pulse clients could dlopen code or tunnel out of the sandbox"
  )
  ++ check (builtins.elem "/share/fish" (
    c.environment.pathsToLink or [ ]
  )) "environment.pathsToLink must include /share/fish for completion discovery"
  ++ lib.optionals ((login.HandlePowerKey or "") == "suspend") (
    check (
      (login.PowerKeyIgnoreInhibited or false) == true
    ) "PC must set PowerKeyIgnoreInhibited = true so single power press suspends"
    ++ check (
      !c.services.keyd.enable && c.services.kanata.enable
    ) "PC must disable keyd and enable kanata"
    ++ check (lib.hasInfix "Power Button" (
      c.services.kanata.keyboards.default.extraDefCfg or ""
    )) "Kanata must exclude Power Button so systemd-logind handles power presses"
  )
  ++ lib.optionals ((login.HandleLidSwitch or "") == "suspend") (
    check c.services.acpid.enable "laptop must enable services.acpid for inhibitor-proof lid-close locking"
    ++ check (
      c.services.acpid.handlers ? lid-close-lock
    ) "laptop must define services.acpid.handlers.lid-close-lock"
  )
)
