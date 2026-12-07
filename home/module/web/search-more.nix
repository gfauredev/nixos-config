# Additional search engines configs (for launchers where Firefox builtins need explicit URLs)
let
  mkQuery = name: template: param: aliases: {
    inherit name;
    urls = [
      {
        inherit template;
        params = [
          {
            name = param;
            value = "{searchTerms}";
          }
        ];
      }
    ];
    definedAliases = if builtins.isList aliases then aliases else [ aliases ];
  };
in
{
  google = mkQuery "Google" "https://www.google.com/search" "q" [
    "g"
    "ggl"
  ];
  ddg = mkQuery "DuckDuckGo" "https://duckduckgo.com/" "q" [
    "dd"
    "ddg"
  ];
  ebay = mkQuery "eBay" "https://www.ebay.fr/sch/i.html" "_nkw" "eb";
  wikipedia = mkQuery "Wikipedia (en)" "https://en.wikipedia.org/w/index.php" "search" [
    "w"
    "we"
  ];
}
