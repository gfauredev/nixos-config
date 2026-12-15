# Chromium managed search engines, derived from the Firefox ones (search.nix & search-more.nix)
# See https://chromeenterprise.google/policies/#SiteSearchSettings
{ lib }:
let
  # Explicit URLs from search-more.nix replace Firefox builtins (alias-only entries, without urls)
  engines = lib.filterAttrs (_: engine: engine ? urls) (
    import ./search.nix // import ./search-more.nix
  );

  toUrl =
    {
      template,
      params ? [ ],
      ...
    }:
    let
      separator = if lib.hasInfix "?" template then "&" else "?";
      query = lib.concatMapStringsSep "&" (param: "${param.name}=${toString param.value}") params;
    in
    template + lib.optionalString (params != [ ]) (separator + query);

  # One entry per alias (Chromium supports a single shortcut per engine)
  entries = lib.concatLists (
    lib.mapAttrsToList (
      key: engine:
      map (shortcut: {
        name = engine.name or key;
        inherit shortcut;
        url = toUrl (builtins.head engine.urls);
      }) (engine.definedAliases or [ ])
    ) engines
  );

  # Shortcuts must be unique, keep the first definition
  uniqueEntries =
    (builtins.foldl'
      (
        acc: entry:
        if acc.seen ? ${entry.shortcut} then
          acc
        else
          {
            seen = acc.seen // {
              ${entry.shortcut} = true;
            };
            list = acc.list ++ [ entry ];
          }
      )
      {
        seen = { };
        list = [ ];
      }
      entries
    ).list;

  default = engines.ecosia; # Same as Firefox
in
{
  DefaultSearchProviderEnabled = true;
  DefaultSearchProviderName = default.name;
  DefaultSearchProviderSearchURL = toUrl (builtins.head default.urls);
  SiteSearchSettings = lib.take 100 uniqueEntries; # Policy maximum
}
