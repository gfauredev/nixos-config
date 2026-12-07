{
  pkgs,
  pkgs-unstable,
  lib,
  ...
}: # CLI and GUI text editors
{
  imports = [
    ./helix
  ];

  options.editor = with lib; {
    desktop = mkOption {
      type = types.str;
      default = "Helix";
      description = "Main text editor desktop entry name (without .desktop)";
    };

    commonPackages = mkOption {
      type = types.listOf types.package;
      default = [ ];
      description = ''
        Packages available to all the text editors, everywhere on the system
      '';
    };
  };

  # Lean native LSPs/formatters shared by servers and desktops (heavy JVM/.NET/Node/Deno LSPs live in home/desktop.nix)
  config.editor.commonPackages = with pkgs; [
    harper # Grammar/spell checker LSP (Rust, fast)
    pkgs-unstable.nixd # "Official" Nix LSP
    nurl # Get FOD’s hashes without rebuilding everything
    nix-update # Auto update flakes, FODs hashes…
    nufmt # Nushell formatter
    pkgs-unstable.nixfmt # Formatter
    pkgs-unstable.nixfmt-tree # Format a whole directory of nix files
    shellcheck # Shell script analysis
    shfmt # Shell script formatter
    taplo # TOML LSP
  ];
}
