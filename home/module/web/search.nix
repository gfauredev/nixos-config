# Search engines configs
let
  toList = x: if builtins.isList x then x else [ x ];
  mkQuery =
    name: template: param: aliases:
    (if name != null then { inherit name; } else { })
    // {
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
      definedAliases = toList aliases;
    };
  mkQueryValue = name: template: param: value: aliases: {
    inherit name;
    urls = [
      {
        inherit template;
        params = [
          {
            name = param;
            inherit value;
          }
        ];
      }
    ];
    definedAliases = toList aliases;
  };
  mkPath = name: template: aliases: {
    inherit name;
    urls = [ { inherit template; } ];
    definedAliases = toList aliases;
  };
  mkBuiltinAlias = alias: {
    metaData.alias = alias; # Builtin, only supports adding alias
  };
in
{
  alternativeto = mkQuery "AlternativeTo" "https://alternativeto.net/browse/search/" "q" "alt";
  aliexpress = mkPath "AliExpress" "https://fr.aliexpress.com/w/wholesale-{searchTerms}.html" [
    "al"
    "ali"
  ];
  amazon = mkQuery "Amazon" "https://www.amazon.fr/s/" "field-keywords" [
    "am"
    "amz"
  ];
  archwiki =
    mkQuery "ArchLinux Wiki" "https://wiki.archlinux.org/index.php?title=Special:Search" "search"
      "aw";
  brave = mkQuery "Brave Search" "https://search.brave.com/search" "q" [
    "bs"
    "br"
  ];
  bluesky = mkQuery "Bluesky" "https://bsky.app/search" "q" "bsky";
  cdiscount = mkPath "CDiscount" "https://www.cdiscount.com/search/10/{searchTerms}" "cd";
  chatgpt = mkQuery "ChatGPT" "https://chatgpt.com/" "q" "gpt";
  datasheetcatalog =
    mkQuery "DataSheetCatalog" "https://search.datasheetcatalog.net/key/" "key"
      "dsc";
  deepl-en-fr = mkPath "DeepL en->fr" "https://www.deepl.com/translator#en/fr/{searchTerms}" "en-fr";
  deepl-fr-en = mkPath "DeepL fr->en" "https://www.deepl.com/translator#fr/en/{searchTerms}" "fr-en";
  deepl-fr-es = mkPath "DeepL fr->es" "https://www.deepl.com/translator#fr/es/{searchTerms}" "fr-es";
  deepseek = mkQuery "DeepSeek" "https://chat.deepseek.com/" "q" "ds";
  ddg = mkBuiltinAlias "ddg";
  ebay = mkBuiltinAlias "bay";
  ecosia = mkQuery "Ecosia" "https://www.ecosia.org/search" "q" [
    "e"
    "eco"
  ];
  f-droid = mkQuery "F-Droid" "https://search.f-droid.org/" "q" "fdroid";
  github = mkQuery "GitHub" "https://github.com/search" "q" [
    "gh"
    "git"
  ];
  gitlab = mkQuery "GitLab" "https://gitlab.com/search" "q" "gl";
  google = mkBuiltinAlias "g";
  googlemaps = mkPath "Google Maps" "https://www.google.com/maps/search/{searchTerms}/" [
    "gm"
    "map"
    "maps"
  ];
  googlescholar = mkQuery "Google Scholar" "https://scholar.google.com/scholar" "q" "gs";
  googletranslate = mkQuery "Google Translate" "https://translate.google.com/" "text" "gt";
  gigablast = mkQuery "Gigablast" "https://gigablast.org/web" "q" "gb";
  hister = mkQuery "Hister" "https://demo.hister.org" "q" "hi";
  helixdocs = mkQuery "Helix Docs" "https://docs.helix-editor.com" "search" "hx";
  homemanagerissues =
    mkQueryValue "Home Manager Issues" "https://github.com/nix-community/home-manager/issues" "q"
      "is:issue+is:open+{searchTerms}"
      "hmissue";
  homemanageroptions =
    mkQuery "Home Manager Options"
      "https://nix-community.github.io/home-manager/options/home-manager/index.html"
      "search"
      "hm";
  idealo = mkQuery "Idealo" "https://www.idealo.fr/prechcat.html" "q" [
    "idea"
    "shop"
  ];
  leboncoin = mkQuery "LeBonCoin" "https://www.leboncoin.fr/recherche" "text" "lbc";
  mdn = mkQuery null "https://developer.mozilla.org/fr/search" "q" "mdn";
  mojeek = mkQuery null "https://www.mojeek.com/search" "q" "mj";
  mistral = mkQuery "Mistral" "https://chat.mistral.ai/chat" "q" [
    "mist"
    "chat"
  ];
  mynixos = mkQuery "MyNixOS" "https://mynixos.com/search" "q" [
    "nix"
    "mynix"
  ];
  nixoptions = mkQuery "NixOS Options" "https://search.nixos.org/options" "query" "opt";
  nixwiki = mkQuery "NixOS Wiki" "https://wiki.nixos.org/w/index.php" "search" "nw";
  nixpkgsissues =
    mkQueryValue "Nixpkgs Issues" "https://github.com/NixOS/nixpkgs/issues" "q"
      "is:issue+is:open+{searchTerms}"
      "nissue";
  nixpackages = mkQuery "Nix Packages" "https://search.nixos.org/packages" "query" "pkg";
  nixversions =
    mkQuery "Nix Packages Versions" "https://lazamar.co.uk/nix-versions/" "package"
      "pkgv";
  nixprtracker = mkQuery "Nix PRs Tracker" "https://nixpk.gs/pr-tracker.html" "pr" "nixpr";
  noogle = mkQuery "Noogle" "https://noogle.dev/q" "term" "noo";
  nostoday = mkQuery "Nos.Today" "https://nos.today/search" "q" "nos";
  nostrband = mkQuery "Nostr.Band" "https://nostr.band/" "q" "nostr";
  openstreetmaps = mkQuery "Open Street Maps" "https://www.openstreetmap.org/search" "query" "m";
  pcpartpicker = mkQuery "PC Part Picker" "https://fr.pcpartpicker.com/search" "q" "pcpp";
  searchix = mkQuery "Searchix" "https://searchix.alanpearce.eu/" "query" "six";
  startpage = mkBuiltinAlias "sp";
  searxng1 = mkQuery "Ononoky SearxNG" "https://searx.ononoki.org/search" "q" "ono";
  searxng2 = mkQuery "Hbubli SearxNG" "https://search.hbubli.cc" "q" "hbb";
  searxng3 = mkQuery "Utilibre SearxNG" "https://search.utilibre.org" "q" "ul";
  typstdocs = mkPath "Typst Docs" "https://typst.app/docs/{searchTerms}" [
    "typ"
    "typst"
  ];
  wikipedia = mkBuiltinAlias "w";
  wikipedia-fr = mkQuery "Wikipedia (fr)" "https://fr.wikipedia.org/w/index.php" "search" [
    "wf"
    "wiki"
  ];
  wikigrapher = {
    name = "WikiGrapher";
    urls = [
      {
        template = "https://wikigrapher.com/paths";
        params = [
          {
            name = "sourceTitle";
            value = "{searchTerms}";
          }
          {
            name = "skip";
            value = 0;
          }
          {
            name = "limit";
            value = 5;
          }
          {
            name = "fetch";
            value = "true";
          }
        ];
      }
    ];
    definedAliases = [ "wg" ];
  };
  wolframalpha = mkQuery "WolframAlpha" "https://www.wolframalpha.com/input/" "i" [
    "wa"
    "alpha"
  ];
  yeggi = mkPath "Yeggi" "https://www.yeggi.com/q/{searchTerms}/" [
    "yeggi"
    "3d"
    "model"
  ];
  youtube = mkQuery "YouTube" "https://www.youtube.com/results" "search_query" [
    "y"
    "yt"
  ];
  bing.metaData.hidden = true; # Bing
  tabs = mkBuiltinAlias "tb";
  bookmarks = mkBuiltinAlias "bm";
  history = mkBuiltinAlias "hist";
  actions = mkBuiltinAlias "act";
}
