{
  config,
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
    package = pkgs-unstable.helix;
    defaultEditor = true;
    extraPackages = config.editor.commonPackages ++ [
      hx-blame
      hx-ltex
      hx-open-latest-pdf
    ];
    settings = {
      theme = "catppuccin-trans"; # Stylix helix target disabled (base16 treesitter)
      editor = {
        auto-format = true;
        auto-save = {
          # focus-lost = true;
          after-delay = {
            enable = true;
            timeout = 3000;
          };
        };
        # soft-wrap.enable = true;
        line-number = "relative";
        cursor-shape = {
          normal = "underline";
          select = "block";
          insert = "bar";
        };
        indent-guides.render = true;
        inline-diagnostics = {
          cursor-line = "hint";
          other-lines = "error";
        };
        lsp = {
          display-progress-messages = true;
          display-inlay-hints = true;
        };
        mouse = false; # Disable mouse support, just annoying
      };
      keys =
        let
          mult = 8; # Quicker movements multiplier
          default = {
            c = "move_char_left"; # h bépo equivalent
            t = "move_visual_line_down"; # k bépo equivalent
            s = "move_visual_line_up"; # j bépo equivalent
            r = "move_char_right"; # l bépo equivalent
            C = "extend_to_line_start"; # B, quicker vgl
            # C = "move_prev_long_word_start"; # B alternative
            T = builtins.genList (_: "move_visual_line_down") mult; # j×8 quicker
            S = builtins.genList (_: "move_visual_line_up") mult; # k×8 quicker
            R = "extend_to_line_end"; # E, quicker vgh
            # R = "move_next_long_word_end"; # E alternative
            h = "find_till_char"; # t replacement
            H = "till_prev_char"; # T replacement
            j = "replace"; # r replacement
            J = "replace_with_yanked"; # R replacement
            k = "select_regex"; # s replacement
            K = "split_selection"; # S replacement
            l = "change_selection"; # c replacement
            L = "copy_selection_on_prev_line"; # A-c replacement
            C-l = "copy_selection_on_next_line"; # C replacement
            A-l = [
              # A-c + C quicker replacement
              "copy_selection_on_prev_line"
              "copy_selection_on_next_line"
            ];
            "’" = "command_mode"; # : bépo quicker alternative
            "»" = "indent"; # > bépo quicker alternative
            "«" = "unindent"; # < bépo quicker alternative
            ret = ":write"; # Quickly write file (Return)
            C-s = ":write"; # Quickly write file (Return)
            S-ret = ":write-quit!"; # Force write & quit (Return)
            C-ret = ":write-buffer-close!"; # Force write & quit buffer (Return)
            D = [
              "extend_line_below"
              "delete_selection"
            ]; # Delete line
            space.t = "goto_word"; # Jump to a tag
            X = "keep_selections";
            A-X = "remove_selections";
            G = "goto_line";
          };
          window = {
            # Window sub mode
            c = "jump_view_left"; # h bépo equivalent
            t = "jump_view_down"; # k bépo equivalent
            s = "jump_view_up"; # j bépo equivalent
            r = "jump_view_right"; # l bépo equivalent
            C = "swap_view_left"; # H bépo equivalent
            T = "swap_view_down"; # K bépo equivalent
            S = "swap_view_up"; # J bépo equivalent
            R = "swap_view_right"; # L bépo equivalent
            v = "vsplit"; # Vertical right split
            w = "vsplit"; # Vertical right split
            h = "hsplit"; # Horizontal bottom split
            W = "hsplit"; # Horizontal bottom split
          };
        in
        {
          normal = default // {
            "C-w" = window;
            space = {
              t = "goto_word"; # Jump to a tag (preserved from default)
              u = "select_references_to_symbol_under_cursor"; # Select all Usages
              U = "goto_reference"; # Select a Usage to go to
              h = "hover"; # Show Help
              space = "command_palette"; # Show all the commands
              w = window;
              # Print current line git blame (pass filename via quoted heredoc to avoid shell injection)
              B = ":echo %sh{hx-blame %{cursor_line} - <<'__HX_BLAME_EOF__'\n%{buffer_name}\n__HX_BLAME_EOF__\n}";
            };
            g = {
              # GO TO
              # g = "goto_file_start"; # Default
              # e = "goto_last_line"; # Default
              # f = "goto_file"; # Default
              c = "goto_line_start";
              T = "move_line_down";
              S = "move_line_up";
              r = "goto_line_end";
              space = "goto_first_nonwhitespace";
              F = "goto_last_modified_file";
              m = "goto_window_center";
              u = "goto_reference";
              h = "hover";
              R = "goto_reference";
              d = "goto_definition";
              l = "goto_declaration";
            };
            "#" = {
              # "#" sub mode (shell or files related commands)
              # Open most recently edited PDF file
              p = ":run-shell-command hx-open-latest-pdf";
              # Start / stop LTeX+ LSP manually on demand (uses gitignored .ltex.ignore marker)
              l = [
                ":sh hx-ltex on"
                ":lsp-restart"
              ];
              L = [
                ":sh hx-ltex off"
                ":lsp-restart"
              ];
            };
            z = {
              # View mode
              c = "align_view_center";
              t = "scroll_down";
              s = "scroll_up";
              r = "align_view_top";
              T = "page_down";
              S = "page_up";
              b = "align_view_bottom";
            };
          };
          select = default // {
            c = "extend_char_left"; # h bépo equivalent
            t = "extend_visual_line_down"; # j bépo equivalent
            s = "extend_visual_line_up"; # k bépo equivalent
            r = "extend_char_right"; # l bépo equivalent
            T = builtins.genList (_: "extend_visual_line_down") mult; # j×8 quicker
            S = builtins.genList (_: "extend_visual_line_up") mult; # k×8 quicker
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
            # ltex is gated by required-root-patterns = [".ltex.ignore"]: starts only when toggled via `# l` / `hx-ltex on`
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
            # ltex is gated by required-root-patterns = [".ltex.ignore"]: starts only when toggled via `# l` / `hx-ltex on`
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
          (mkProseLang "asciidoc" [ ])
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
          # Never auto-started: requires gitignored `.ltex.ignore` marker (toggle manually with `# l` / `# L` or `hx-ltex`)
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
