{
  lib,
  c,
  check,
  ...
}: # Shell tooling: completions and Nix CLI helper
lib.optionals (c.programs.carapace.enable or false) (
  check (
    c.xdg.configFile ? "carapace/specs/nft.yaml"
  ) "Carapace nft.yaml completion spec must be installed"
)
++ check (c.programs.nh.enable or false) "Home Manager must enable programs.nh"
