{
  config,
  lib,
  pkgs,
  pkgs-unstable,
  ...
}:
let
  hx-blame = pkgs.writeShellApplication {
    name = "hx-blame";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.git
    ];
    text = ''
      line="''${1:-}"
      if [ "''${2:-}" = "-" ]; then
        IFS= read -r file || file=""
      else
        file="''${2:-}"
      fi
      case "$line" in
      "" | *[!0-9]*)
        printf 'Invalid line number\n' >&2
        exit 2
        ;;
      esac
      hash=$(git blame -p -L"$line",+1 -- "$file" 2>/dev/null | head -n1 | cut -d' ' -f1 || true)
      case "$hash" in
      "" | 00000000*) printf 'Not committed yet\n' ;;
      *) git show --no-patch --format='%h (%an: %ar): %s' "$hash" ;;
      esac
    '';
  };
  hx-open-latest-pdf = pkgs.writeShellApplication {
    name = "hx-open-latest-pdf";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.findutils
      pkgs.xdg-utils
    ];
    text = ''
      latest=$(find . -maxdepth 1 -name '*.pdf' -printf '%T@ %p\n' | sort -rn | head -n1 | cut -d' ' -f2- || true)
      if [ -n "$latest" ]; then
        exec xdg-open "$latest"
      else
        printf 'No PDF file found in current directory\n' >&2
        exit 1
      fi
    '';
  };
  hx-ltex = pkgs.writeShellApplication {
    name = "hx-ltex";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.git
    ];
    text = ''
      action="''${1:-toggle}"
      root=$(git rev-parse --show-toplevel 2>/dev/null || pwd)
      marker="$root/.ltex.ignore"
      case "$action" in
      on | start | enable)
        : > "$marker"
        printf 'LTeX+ enabled (%s)\n' "$marker"
        ;;
      off | stop | disable)
        rm -f "$marker" .ltex.ignore
        printf 'LTeX+ disabled (%s)\n' "$marker"
        ;;
      toggle)
        if [ -e "$marker" ] || [ -e .ltex.ignore ]; then
          rm -f "$marker" .ltex.ignore
          printf 'LTeX+ disabled (%s)\n' "$marker"
        else
          : > "$marker"
          printf 'LTeX+ enabled (%s)\n' "$marker"
        fi
        ;;
      *)
        printf 'Usage: hx-ltex [on|off|toggle]\n' >&2
        exit 2
        ;;
      esac
    '';
  };
in
{
  programs.helix = {
    enable = true;
    package = pkgs-unstable.helix; # Bleeding edge features wanted
    defaultEditor = true;
    extraPackages = config.editor.commonPackages ++ [
      hx-blame
      hx-ltex
      hx-open-latest-pdf
    ];
    # Editor behavior & bépo keymap shared with the live ISO, plus bindings calling the scripts above
    settings = lib.recursiveUpdate (import ./settings.nix) {
      theme = "catppuccin-trans"; # Stylix helix target disabled (base16 treesitter)
      keys.normal = {
        # Print current line git blame (pass filename via quoted heredoc to avoid shell injection)
        space.B = ":echo %sh{hx-blame %{cursor_line} - <<'__HX_BLAME_EOF__'\n%{buffer_name}\n__HX_BLAME_EOF__\n}";
        "#" = {
          # "#" sub mode (shell or files related commands)
          # Open most recently edited PDF file
          p = ":run-shell-command hx-open-latest-pdf";
          # Toggle / stop the LTeX+ LSP on demand (gitignored .ltex.ignore marker gates it)
          # %sh{} runs before the next command; :sh is asynchronous and would race :lsp-restart
          l = [
            ":echo %sh{hx-ltex toggle}"
            ":lsp-restart ltex"
          ];
          L = [
            ":echo %sh{hx-ltex off}"
            ":lsp-restart ltex"
          ];
        };
      };
    };
    languages = {
      # Keep up to date with https://github.com/helix-editor/helix/blob/master/languages.toml
      language =
        let
          ts-lsp = {
            name = "typescript-language-server";
            except-features = [ "format" ];
          };
          deno-fmt = {
            command = "deno";
            args = [
              "fmt"
              "-"
              "--ext"
              "md"
            ];
          };
          google-java-format = {
            command = "google-java-format";
            args = [ "-" ];
          };
          sql-formatter = {
            command = "sql-formatter";
            args = [
              "-l"
              "postgresql"
            ];
          };
          typstyle = {
            command = "typstyle";
            args = [
              "--line-width=80"
              "--indent-width=2"
              "--wrap-text"
            ];
          };
          mkHarperLang = name: language-servers: {
            inherit name;
            language-servers = language-servers ++ [ "harper" ];
          };
          mkProseLang = name: language-servers: {
            inherit name;
            language-servers = language-servers ++ [
              "harper"
              "ltex"
            ];
          };
        in
        [
          {
            name = "nix";
            language-servers = [
              "nixd" # "nil"
              "harper"
            ];
            auto-format = true;
            formatter.command = "nixfmt";
          }
          {
            name = "nu";
            scope = "source.nu";
            injection-regex = "nu";
            file-types = [
              "nu"
              "nuon"
              "nush"
              "nushell"
            ];
            shebangs = [ "nu" ];
            comment-token = "#";
            indent = {
              tab-width = 2;
              unit = "  ";
            };
            language-servers = [
              "nu-lsp"
            ];
          }
          {
            name = "python";
            language-servers = [
              "ty"
              "ruff"
              "harper"
            ];
            auto-format = true;
          }
          {
            name = "typst";
            # ltex is gated by required-root-patterns = [".ltex.ignore"]: starts only when toggled via `# l`
            language-servers = [
              "tinymist"
              "harper"
              "ltex"
            ];
            formatter = typstyle;
            auto-format = true;
          }
          {
            name = "markdown";
            # ltex is gated by required-root-patterns = [".ltex.ignore"]: starts only when toggled via `# l`
            language-servers = [
              "marksman"
              # "markdown-oxide"
              # "rumdl"
              "harper"
              "ltex"
            ];
            formatter = deno-fmt;
            auto-format = true;
          }
          {
            name = "cpp";
            language-servers = [
              "clangd"
              "harper"
            ];
            auto-format = true;
          }
          {
            name = "c";
            file-types = [
              "c"
              "h"
            ];
            language-servers = [
              "clangd"
              "harper"
            ];
            auto-format = true;
          }
          {
            name = "java";
            language-servers = [
              "jdtls"
              "harper"
            ];
            formatter = google-java-format;
            auto-format = true;
          }
          {
            name = "bash";
            language-servers = [
              "bash-language-server"
              "harper"
            ];
            auto-format = true;
          }
          {
            name = "javascript";
            language-servers = [
              ts-lsp
              "biome"
              "harper"
            ];
            auto-format = true;
          }
          {
            name = "typescript";
            language-servers = [
              ts-lsp
              "biome"
              "harper"
            ];
            auto-format = true;
          }
          {
            name = "jsx";
            language-servers = [
              ts-lsp
              "biome"
              "harper"
            ];
            auto-format = true;
          }
          {
            name = "tsx";
            language-servers = [
              ts-lsp
              "biome"
              "harper"
            ];
            auto-format = true;
          }
          {
            name = "git-commit";
            language-servers = [
              "harper"
              "ltex"
            ];
            auto-format = true;
          }
          {
            name = "git-rebase";
            language-servers = [
              "harper"
            ];
            auto-format = true;
          }
          {
            name = "plaintext";
            scope = "text.plain";
            file-types = [ "txt" ];
            language-servers = [
              "harper"
              "ltex"
            ];
          }
          {
            name = "plantuml";
            scope = "text.plantuml";
            injection-regex = "plantuml";
            file-types = [
              "pu"
              "puml"
            ];
            comment-token = "'";
            language-servers = [
            ];
            indent = {
              tab-width = 2;
              unit = "  ";
            };
            auto-format = true;
          }
          {
            name = "verilog";
            language-servers = [ "svls" ];
            auto-format = true;
          }
          {
            name = "sql";
            language-servers = [ "sqls" ];
            formatter = sql-formatter;
            auto-format = true;
          }
          # Additional Harper-supported languages (preserving Helix's default LSPs)
          # Helix has no built-in asciidoc entry, so it must declare scope and file-types
          {
            name = "asciidoc";
            scope = "text.asciidoc";
            file-types = [
              "adoc"
              "asciidoc"
            ];
            comment-token = "//";
            language-servers = [
              "harper"
              "ltex"
            ];
          }
          (mkProseLang "html" [
            "vscode-html-language-server"
            "superhtml"
          ])
          (mkProseLang "latex" [ "texlab" ])
          (mkProseLang "mail" [ ])
          (mkProseLang "org" [ ])
          (mkHarperLang "c-sharp" [ "omnisharp" ])
          (mkHarperLang "clojure" [ "clojure-lsp" ])
          (mkHarperLang "cmake" [
            "neocmakelsp"
            "cmake-language-server"
          ])
          (mkHarperLang "dart" [ "dart" ])
          (mkHarperLang "elixir" [ "elixir-ls" ])
          (mkHarperLang "gleam" [ "gleam" ])
          (mkHarperLang "go" [
            "gopls"
            "golangci-lint-lsp"
          ])
          (mkHarperLang "groovy" [ ])
          (mkHarperLang "haskell" [ "haskell-language-server" ])
          (mkHarperLang "hcl" [ "terraform-ls" ])
          (mkHarperLang "jjdescription" [ ])
          (mkHarperLang "kotlin" [ "kotlin-language-server" ])
          (mkHarperLang "lua" [ "lua-language-server" ])
          (mkHarperLang "php" [ "intelephense" ])
          (mkHarperLang "powershell" [ ])
          (mkHarperLang "r" [ "r" ])
          (mkHarperLang "ruby" [
            "ruby-lsp"
            "solargraph"
          ])
          (mkHarperLang "rust" [ "rust-analyzer" ])
          (mkHarperLang "scala" [ "metals" ])
          (mkHarperLang "solidity" [ "solc" ])
          (mkHarperLang "swift" [ "sourcekit-lsp" ])
          (mkHarperLang "toml" [
            "taplo"
            "tombi"
          ])
          (mkHarperLang "zig" [ "zls" ])
        ];
      language-server = {
        biome = {
          command = "biome";
          args = [ "lsp-proxy" ];
        };
        clangd = {
          command = "clangd";
          args = [ "--query-driver=/nix/store/*-gcc-*/bin/*,/nix/store/*-clang-*/bin/*" ];
          config.fallbackFlags = [
            "-Wall"
            "-Wextra"
            "-Wpedantic"
          ];
        };
        # dprint = { command = "dprint"; args = [ "lsp" ]; };
        harper = {
          command = "harper-ls";
          args = [ "--stdio" ];
        };
        ltex = {
          # Disable for the rest of the document with a comment like below
          # LTeX: enabled=false
          # Resolved via $PATH (installed only on desktops via home/desktop.nix to keep JVM off headless servers)
          # Runs as a `java` process: find it with `pgrep -af ltex`, not by process name
          # Never auto-started: requires gitignored `.ltex.ignore` marker (toggle with `# l`, stop with `# L`)
          command = "ltex-ls-plus";
          required-root-patterns = [ ".ltex.ignore" ];
          config.ltex =
            # let ltexConfig = "${config.home.sessionVariables.XDG_CONFIG_HOME}/ltex"; in
            {
              # Uses ltex-ls-plus embedded LanguageTool on demand (system languagetool service is on-demand via `lt`)
              # Change language for the rest of the document with a comment like
              # LTeX: language=en-GB
              language = "auto";
              # completionEnable = true;
              # additionalRules = {
              #   enablePickyRules = true;
              #   motherTongue = "fr";
              # };
              # configurationTarget = {
              #   dictionary = "userExternalFile";
              #   disabledRules = "userExternalFile";
              #   hiddenFalsePositives = "userExternalFile";
              # };
              # dictionary = {
              #   fr = [ ":${ltexConfig}/fr.dict" ];
              #   es = [ ":${ltexConfig}/es.dict" ];
              #   en-GB = [ ":${ltexConfig}/en-GB.dict" ];
              #   en-US = [ ":${ltexConfig}/en-US.dict" ];
              # };
              # disabledRules = {
              #   fr = [ ":${ltexConfig}/fr.disabled" ];
              #   en-GB = [ ":${ltexConfig}/en.disabled" ];
              #   en-US = [ ":${ltexConfig}/en.disabled" ];
              # };
              # enabledRules = {
              #   fr = [ ":${ltexConfig}/fr.enabled" ];
              #   en-GB = [ ":${ltexConfig}/en.enabled" ];
              #   en-US = [ ":${ltexConfig}/en.enabled" ];
              # };
              # hiddenFalsePositives = {
              #   fr = [ ":${ltexConfig}/fr.false" ];
              #   en-GB = [ ":${ltexConfig}/en.false" ];
              #   en-US = [ ":${ltexConfig}/en.false" ];
              # };
            };
        };
        rumdl = {
          command = "rumdl";
          args = [ "server" ];
        };
        ruff = {
          command = "ruff";
          args = [ "server" ];
        };
        svls.command = "svls";
        sqls.command = "sqls";
        tinymist.config = {
          lint.enabled = true;
          projectResolution = "lockDatabase"; # Resolve project main file via tinymist lock DB
          preview.background = {
            enabled = true; # Preview the Typst file
            args = [
              "--open" # Auto open in browser
              "--invert-colors=never" # Real colors
            ];
          };
          # preview.browsing.args = [
          #   "--open" # Auto open in browser
          #   "--invert-colors=never" # Real colors
          # ];
        };
        ty = {
          command = "ty";
          args = [ "server" ];
        };
      };
    };
    themes = {
      catppuccin-trans = {
        inherits = "catppuccin_mocha";
        "ui.background" = "transparent";
      };
    };
  };
}
