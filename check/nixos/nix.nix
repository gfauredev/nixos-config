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
)
