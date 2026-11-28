{
  description = "Guilhem Fauré’s NixOS and Home-manager Configurations";
  inputs = {
    self.submodules = true; # Git submodules for Typst templates
    nixpkgs.url = "github:nixos/nixpkgs/nixos-26.05"; # NixOS Stable
    unstablepkgs.url = "github:nixos/nixpkgs/nixos-unstable"; # NixOS Unstable
    home-manager.url = "github:nix-community/home-manager/release-26.05";
    home-manager.inputs.nixpkgs.follows = "nixpkgs"; # Follow NixOS Stable
    lanzaboote.url = "github:nix-community/lanzaboote"; # Secure Boot
    lanzaboote.inputs.nixpkgs.follows = "nixpkgs"; # Follow NixOS Stable
    hardware.url = "github:NixOS/nixos-hardware/master"; # Hardware Configs
    hardware.inputs.nixpkgs.follows = "nixpkgs"; # Follow NixOS Stable
    # jail-nix.url = "sourcehut:~alexdavid/jail.nix";
    # llm-agents.url = "github:numtide/llm-agents.nix";
    # agents-jail.url = "github:gfauredev/nix-agents-jail";
    # nixpak = {
    #   url = "github:nixpak/nixpak"; # Declarative bubblewrap (sandboxing)
    #   inputs.nixpkgs.follows = "nixpkgs";
    # };
    # impermanence.url = "github:nix-community/impermanence"; # Amnesiac root
    # musnix.url = "github:musnix/musnix"; # Music production, audio perf
    stylix.url = "github:danth/stylix/release-26.05"; # Color themes & fonts
    stylix.inputs.nixpkgs.follows = "nixpkgs"; # Follow NixOS Stable
    # typst-cv.url = ./home/module/typst/cv;
    # typst-letter.url = ./home/module/typst/letter;
    # typst-lib.url = ./home/module/typst/lib;
    # typst-polytech.url = ./home/module/typst/polytech;
    # typst-slide.url = ./home/module/typst/slide;
    # typst-report.url = ./home/module/typst/report;
  };
  outputs =
    {
      self,
      nixpkgs,
      unstablepkgs,
      home-manager,
      lanzaboote,
      hardware,
      stylix,
    }:
    let
      systems = [
        "x86_64-linux" # 64-bit Intel/AMD Linux
        # "riscv64-linux" # 64-bit RISC-V Linux
        # "aarch64-linux" # 64-bit ARM Linux
      ];
      pkgsFor =
        f:
        nixpkgs.lib.genAttrs systems (
          system:
          f {
            inherit system;
            pkgs = import nixpkgs { inherit system; };
            pkgs-unstable = import unstablepkgs { inherit system; };
          }
        );
      system = nixpkgs.lib.nixosSystem;
      home = home-manager.lib.homeManagerConfiguration;
      unfreepkgs = [
        "crush" # Functional Source License, Version 1.1, MIT Future License
        "gitbutler" # Functional Source License, Version 1.1, MIT Future License
        "steam" # Gaming
        "steam-original" # Gaming
        "steam-unwrapped" # Gaming
        "steam-run" # Gaming
        "7zz" # Unfree RAR module
        "uasm" # Unfree RAR module
      ];
      user-def = import ./private/user.nix; # Common users configurations
      # Machines configs
      griffin = {
        stateVersion = "25.05";
        system = "x86_64-linux";
      };
      live = {
        stateVersion = "26.05";
        system = "x86_64-linux";
      };
      # chimera = {
      #   stateVersion = "26.05";
      #   system = "x86_64-linux";
      # };
    in
    {
      # NixOS config, enable: `nixos-rebuild --flake .#hostname` as root
      nixosConfigurations = {
        # Laptop: Griffin, a powerful flying creature
        griffin = system {
          modules = [
            {
              system.stateVersion = griffin.stateVersion;
              nixpkgs.hostPlatform = griffin.system;
            }
            { user-def = nixpkgs.lib.mkDefault user-def; } # Example, overridden by private flake
            ./private/system # Example, overridden by private flake
            ./system/griffin.nix
            lanzaboote.nixosModules.lanzaboote # Secure boot
            hardware.nixosModules.framework-12th-gen-intel # The laptop
          ];
          specialArgs.pkgs-unstable = import unstablepkgs {
            inherit (griffin) system;
            config.allowUnfreePredicate = pkg: builtins.elem (nixpkgs.lib.getName pkg) unfreepkgs;
          };
        };
        # Laptop: Chimera, a flying creature
        # chimera = system {
        #   modules = [
        #     {
        #       system.stateVersion = chimera.stateVersion;
        #       nixpkgs.hostPlatform = chimera.system;
        #     }
        #     ./system/chimera.nix
        #   ];
        # };
        # Desktop: Muses, goddess of arts and music
        # muses = system {
        #   modules = [
        #     {
        #       system.stateVersion = ?;
        #       nixpkgs.hostPlatform = ?;
        #     }
        #     ./system/desktop/muses.nix
        #   ];
        # };
        # Server: Cerberus, a powerful creature with multiple heads
        # cerberus = system {
        #   modules = [
        #     {
        #       system.stateVersion = ?;
        #       nixpkgs.hostPlatform = ?;
        #     }
        #     ./system/server/cerberus.nix
        #   ];
        # };
        # NixOS live (install) ISO image, build with `nix build` thanks to default package
        live = system {
          modules = [
            {
              system.stateVersion = live.stateVersion;
              nixpkgs.hostPlatform = live.system;
            }
            { user-def = nixpkgs.lib.mkDefault user-def; } # Example, overridden by private flake
            ./private/system # Example, overridable by private flake
            "${nixpkgs}/nixos/modules/installer/cd-dvd/installation-cd-minimal.nix"
            ./system/live.nix
          ];
        };
      };
      packages.x86_64-linux.default = self.nixosConfigurations.live.config.system.build.isoImage;
      # home-manager config, enable: `home-manager --flake .#username@hostname`
      homeConfigurations = {
        "gf@griffin" = home {
          pkgs = import nixpkgs {
            # Machines configs
            inherit (griffin) system;
          };
          extraSpecialArgs.pkgs-unstable = import unstablepkgs {
            inherit (griffin) system;
            config.allowUnfreePredicate = pkg: builtins.elem (nixpkgs.lib.getName pkg) unfreepkgs;
          };
          modules = [
            { user = nixpkgs.lib.mkDefault user-def.default; }
            { home.stateVersion = griffin.stateVersion; }
            ./home/griffin.nix
            stylix.homeModules.stylix # Colors & Fonts
          ];
        };
        # "gf@chimera" = home {
        #   pkgs = import nixpkgs {
        #     system = chimera.system;
        #   };
        #   modules = [
        #     { user = nixpkgs.lib.mkDefault user-def.default; }
        #     { home.stateVersion = chimera.stateVersion; }
        #     ./home/chimera.nix
        #     stylix.homeModules.stylix # Colors & Fonts
        #   ];
        # };
      };
      # This configuration’s development shell, preferably enabled with direnv
      devShells = pkgsFor (
        {
          system,
          pkgs,
          pkgs-unstable,
        }:
        {
          default = pkgs.mkShell {
            packages = with pkgs; [
              bash-language-server # Bash, shell script LSP
              cachix # CLI for Nix binary cache
              brightnessctl # Emergency brightness control
              home-manager.packages.${system}.default
              libinput # Input debugging
              keyd # Input debugging
              lpac # Manage eSIMs in a chip (eUICC LPA)
              marksman # Wikilinks, ToC generation…
              pkgs-unstable.nixd # "Official" Nix LSP
              nix-update # Easily update whole flake, including FOD’s hashes
              nurl # Get FOD’s hashes without rebuilding everything
              pkgs-unstable.nixfmt # Formatter
              pkgs-unstable.nixfmt-tree # Format a whole directory of nix files
              nufmt # Nushell formatter
              nvme-cli # NVMe utilities
              sbctl # SecureBoot key manager, used for install with Lanzaboote
              shellcheck # Shell script analysis
              shfmt # Shell script formatter
              statix # Nix linter
              deadnix # Unused Nix binding detector
              taplo # TOML LSP
              ulid # Universally Unique Lexicographically Sortable Identifier generator
              vscode-langservers-extracted # HTML/CSS/JS(ON)
              wev # Evaluate inputs sent to wayland to debug
              yaml-language-server # YAML LSP
              # "Configuration" scripts
              (writeScriptBin "fingerprints-enroll" (pkgs.lib.readFile ./script/fingerprints-enroll.sh))
              (writeScriptBin "hyprunlock.sh" (pkgs.lib.readFile ./script/hyprunlock.sh))
              (writeScriptBin "usbunguard" (pkgs.lib.readFile ./script/usbunguard.sh))
            ];
          };
        }
      );
      checks = pkgsFor (
        { pkgs, pkgs-unstable, ... }:
        {
          formatting = pkgs.runCommand "check-nixfmt" { nativeBuildInputs = [ pkgs-unstable.nixfmt ]; } ''
            find ${self} -name '*.nix' -exec nixfmt --check {} +
            touch $out
          '';
          shellcheck = pkgs.runCommand "check-shellcheck" { nativeBuildInputs = [ pkgs.shellcheck ]; } ''
            find ${self} -path '${self}/home/module/typst' -prune -o -name '*.sh' -print0 \
              | xargs -0 -r shellcheck -s sh
            touch $out
          '';
          statix = pkgs.runCommand "check-statix" { nativeBuildInputs = [ pkgs.statix ]; } ''
            statix check ${self}
            touch $out
          '';
          deadnix = pkgs.runCommand "check-deadnix" { nativeBuildInputs = [ pkgs.deadnix ]; } ''
            deadnix --fail ${self}
            touch $out
          '';
        }
      );
      formatter = pkgsFor ({ pkgs-unstable, ... }: pkgs-unstable.nixfmt-tree);
    };
}
