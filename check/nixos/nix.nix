{
  lib,
  c,
  check,
  isLive,
  ...
}: # Nix daemon trust, binary caches and store garbage collection
lib.optionals (!isLive) (
  check (c.nix.settings.trusted-users == [ "root" ]) "nix.settings.trusted-users must only allow root"
  ++ check (builtins.elem "https://gfauredev.cachix.org" (
    c.nix.settings.extra-substituters or [ ]
  )) "nix.settings.extra-substituters must include https://gfauredev.cachix.org"
  ++ check (builtins.elem "nix-community.cachix.org-1:mB9FSh9qf2dCimDSUo8Zy7bkq5CX+/rkCWyvRCYg3Fs=" (
    c.nix.settings.extra-trusted-public-keys or [ ]
  )) "nix.settings.extra-trusted-public-keys must trust gfauredev upstream nix-community key"
  ++ check (
    c.programs.nh.enable && c.programs.nh.clean.enable && !c.nix.gc.automatic
  ) "machines must enable programs.nh with nh clean replacing nix.gc.automatic"
  ++ check c.nix.optimise.automatic "machines must enable scheduled nix.optimise.automatic"
  ++ check (
    (c.nix.daemonCPUSchedPolicy or "") == "idle" && (c.nix.daemonIOSchedClass or "") == "idle"
  ) "nix-daemon must run with idle CPU and IO scheduling policies"
  ++ check (
    (c.systemd.services.nix-daemon.serviceConfig.OOMScoreAdjust or 0) >= 500
  ) "nix-daemon must set OOMScoreAdjust >= 500 so builds yield to interactive apps"
  ++ check (
    (c.nix.settings.build-dir or "") == "/nix/var/nix/builds"
  ) "nix.settings.build-dir must stay on /nix/var/nix/builds (off noexec /tmp)"
  ++ check (
    (c.systemd.services.nh-clean.serviceConfig.Nice or 0) == 19
  ) "nh-clean.service must run at Nice = 19"
)
