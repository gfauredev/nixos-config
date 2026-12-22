{
  lib,
  c,
  check,
  ...
}: # Shell tooling: completions, Nix CLI helper, Atuin privacy and Git integrity/signing
lib.optionals (c.programs.carapace.enable or false) (
  check (
    c.xdg.configFile ? "carapace/specs/nft.yaml"
  ) "Carapace nft.yaml completion spec must be installed"
)
++ check (c.programs.nh.enable or false) "Home Manager must enable programs.nh"
++ lib.optionals (c.programs.atuin.enable or false) (
  check (
    (c.programs.atuin.settings.update_check or true) == false
  ) "Atuin must disable startup update_check (version is pinned by Nix)"
)
++ lib.optionals (c.programs.git.enable or false) (
  check ((c.programs.git.signing.signByDefault or false) == true) "Git must enable signByDefault"
  ++ check (
    (c.programs.git.settings.transfer.fsckObjects or false) == true
    && (c.programs.git.settings.fetch.fsckObjects or false) == true
    && (c.programs.git.settings.receive.fsckObjects or false) == true
  ) "Git must enable fsckObjects on transfer, fetch, and receive"
)
