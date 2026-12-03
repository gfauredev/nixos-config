{
  description = "Guilhem Fauré’s NixOS and Home-manager Configurations";
  inputs = {
    # self.submodules = true; # Use Git submodules from flake
    nixpkgs.url = "github:nixos/nixpkgs/nixos-26.05"; # NixOS Stable
    unstablepkgs.url = "github:nixos/nixpkgs/nixos-unstable"; # NixOS Unstable
    home-manager.url = "github:nix-community/home-manager/release-26.05";
    home-manager.inputs.nixpkgs.follows = "nixpkgs"; # Follow NixOS Stable
    lanzaboote.url = "github:nix-community/lanzaboote/v1.2.0"; # Secure Boot
    lanzaboote.inputs.nixpkgs.follows = "nixpkgs"; # Follow NixOS Stable
    hardware.url = "github:NixOS/nixos-hardware/master"; # Hardware Configs
    hardware.inputs.nixpkgs.follows = "nixpkgs"; # Follow NixOS Stable
    nixpak.url = "github:nixpak/nixpak"; # Declarative bubblewrap (sandboxing)
    nixpak.inputs.nixpkgs.follows = "nixpkgs"; # Follow NixOS Stable
    # impermanence.url = "github:nix-community/impermanence"; # Amnesiac root TODO configure
    # musnix.url = "github:musnix/musnix"; # Music production, audio perf
    stylix.url = "github:danth/stylix/release-26.05"; # Color themes & fonts
    stylix.inputs.nixpkgs.follows = "nixpkgs"; # Follow NixOS Stable
  };
  outputs =
    {
      self,
      nixpkgs,
      unstablepkgs,
      home-manager,
      lanzaboote,
      hardware,
      nixpak,
      stylix,
    }:
    let
      systems = [
        "x86_64-linux" # 64-bit Intel/AMD Linux
        # "riscv64-linux" # 64-bit RISC-V Linux
        # "aarch64-linux" # 64-bit ARM Linux
      ];
      perSystem = nixpkgs.lib.genAttrs systems (
        system:
        let
          unfreeConfig.allowUnfreePredicate = pkg: builtins.elem (nixpkgs.lib.getName pkg) unfreepkgs;
        in
        {
          inherit system;
          pkgs = import nixpkgs { inherit system; };
          pkgs-unstable = import unstablepkgs {
            inherit system;
            config = unfreeConfig;
          };
        }
      );
      pkgsFor = f: nixpkgs.lib.genAttrs systems (system: f perSystem.${system});
      system = nixpkgs.lib.nixosSystem;
      home = home-manager.lib.homeManagerConfiguration;
      unfreepkgs = [
        "gitbutler" # Functional Source License, Version 1.1, MIT Future License
        "steam" # Gaming
        "steam-original" # Gaming
        "steam-unwrapped" # Gaming
        "steam-run" # Gaming
        "7zz" # Unfree RAR module
        "uasm" # Unfree RAR module
      ];
      user-def = import ./private/user.nix; # Common users configurations
      # Machines configs TODO Consider deduplicating config between systems, generate from a minimal set of values like stateversion, system, name, type…
      griffin = {
        stateVersion = "25.05";
        system = "x86_64-linux";
      };
      chimera = {
        stateVersion = "26.11";
        system = "x86_64-linux";
      };
      cerberus = {
        stateVersion = "26.11";
        system = "x86_64-linux";
      };
      live = {
        stateVersion = "26.11"; # TODO Consider always latest
        system = "x86_64-linux";
      };
    in
    {
      # NixOS config, enable: `nixos-rebuild --flake .#hostname` as root
      nixosConfigurations = {
        # Laptop: Griffin, a powerful flying creature
        griffin = system {
          modules = [
            {
              system.stateVersion = griffin.stateVersion;
              nixpkgs.pkgs = perSystem.${griffin.system}.pkgs;
            }
            { user-def = nixpkgs.lib.mkDefault user-def; } # Example, overridden by private flake
            ./private/system # Example, overridden by private flake
            ./system/griffin.nix
            lanzaboote.nixosModules.lanzaboote # Secure boot
            hardware.nixosModules.framework-12th-gen-intel # The laptop
          ];
          specialArgs.pkgs-unstable = perSystem.${griffin.system}.pkgs-unstable;
        };
        # Laptop: Chimera, a flying creature
        chimera = system {
          modules = [
            {
              system.stateVersion = chimera.stateVersion;
              nixpkgs.pkgs = perSystem.${chimera.system}.pkgs;
            }
            { user-def = nixpkgs.lib.mkDefault user-def; } # Example, overridden by private flake
            ./private/system # Example, overridden by private flake
            ./system/chimera.nix
            lanzaboote.nixosModules.lanzaboote # Secure boot
          ];
          specialArgs.pkgs-unstable = perSystem.${chimera.system}.pkgs-unstable;
        };
        # Server: Cerberus, a powerful creature with multiple heads
        cerberus = system {
          modules = [
            {
              system.stateVersion = cerberus.stateVersion;
              nixpkgs.pkgs = perSystem.${cerberus.system}.pkgs;
            }
            { user-def = nixpkgs.lib.mkDefault user-def; } # Example, overridden by private flake
            ./private/system # Example, overridden by private flake
            ./system/cerberus.nix
            lanzaboote.nixosModules.lanzaboote # Secure boot
          ];
          specialArgs.pkgs-unstable = perSystem.${cerberus.system}.pkgs-unstable;
        };
        # NixOS live (install) ISO image, build with `nix build` thanks to default package
        live = system {
          modules = [
            {
              system.stateVersion = live.stateVersion;
              nixpkgs.pkgs = perSystem.${live.system}.pkgs;
            }
            { user-def = nixpkgs.lib.mkDefault user-def; } # Example, overridden by private flake
            ./private/system # Example, overridable by private flake
            "${nixpkgs}/nixos/modules/installer/cd-dvd/installation-cd-minimal.nix"
            ./system/live.nix
          ];
          specialArgs.pkgs-unstable = perSystem.${live.system}.pkgs-unstable;
        };
      };
      packages.x86_64-linux.default = self.nixosConfigurations.live.config.system.build.isoImage;
      # home-manager config, enable: `home-manager --flake .#username@hostname`
      # TODO Add all the users to all the systems by default
      homeConfigurations = nixpkgs.lib.mapAttrs' (
        _: u:
        nixpkgs.lib.nameValuePair "${u.name}@griffin" (home {
          inherit (perSystem.${griffin.system}) pkgs;
          extraSpecialArgs = {
            inherit (perSystem.${griffin.system}) pkgs-unstable;
            inherit nixpak;
          };
          modules = [
            { user = nixpkgs.lib.mkDefault u; }
            { home.stateVersion = griffin.stateVersion; }
            ./home/griffin.nix
            stylix.homeModules.stylix # Colors & Fonts
          ];
        })
      ) user-def.users-extended;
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
              brightnessctl # Emergency brightness control
              cachix # CLI for Nix binary cache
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
              lynis # System security auditing TODO flake checks
              vulnix # NixOS vulnerability scanner TODO flake checks
              taplo # TOML LSP
              ulid # Universally Unique Lexicographically Sortable Identifier generator
              vscode-langservers-extracted # HTML/CSS/JS(ON)
              wev # Evaluate inputs sent to wayland to debug
              yaml-language-server # YAML LSP
              # "Configuration" scripts
              (writeScriptBin "fingerprints-enroll" (pkgs.lib.readFile ./script/fingerprints-enroll.sh))
              (writeScriptBin "hyprunlock" (pkgs.lib.readFile ./script/hyprunlock.sh))
              (writeScriptBin "usbunguard" (pkgs.lib.readFile ./script/usbunguard.sh))
            ];
          };
        }
      );
      checks = pkgsFor (
        {
          system,
          pkgs,
          pkgs-unstable,
        }:
        {
          formatting = pkgs.runCommand "check-nixfmt" { nativeBuildInputs = [ pkgs-unstable.nixfmt ]; } ''
            find ${self} -path '${self}/home/module/typst' -prune -o -name '*.nix' -exec nixfmt --check {} +
            touch $out
          '';
          shellcheck = pkgs.runCommand "check-shellcheck" { nativeBuildInputs = [ pkgs.shellcheck ]; } ''
            find ${self} -path '${self}/home/module/typst' -prune -o -name '*.sh' -print0 \
              | xargs -0 -r shellcheck -s sh
            touch $out
          '';
          statix = pkgs.runCommand "check-statix" { nativeBuildInputs = [ pkgs.statix ]; } ''
            statix check --ignore ${self}/home/module/typst ${self}
            touch $out
          '';
          deadnix = pkgs.runCommand "check-deadnix" { nativeBuildInputs = [ pkgs.deadnix ]; } ''
            find ${self} -path '${self}/home/module/typst' -prune -o -name '*.nix' -exec deadnix --fail {} +
            touch $out
          '';
          gitleaks = pkgs.runCommand "check-gitleaks" { nativeBuildInputs = [ pkgs.gitleaks ]; } ''
            gitleaks dir --no-banner --config ${self}/.gitleaks.toml ${self}
            touch $out
          '';
        }
        // pkgs.lib.optionalAttrs (system == griffin.system) {
          eval-nixos-griffin = pkgs.runCommand "eval-nixos-griffin" { } ''
            printf '%s\n' ${builtins.unsafeDiscardStringContext self.nixosConfigurations.griffin.config.system.build.toplevel.drvPath} > $out
          '';
          eval-home-griffin = pkgs.runCommand "eval-home-griffin" { } ''
            printf '%s\n' ${
              builtins.unsafeDiscardStringContext
                self.homeConfigurations."${user-def.users.gf.name}@griffin".activationPackage.drvPath
            } > $out
          '';
        }
        // pkgs.lib.optionalAttrs (system == live.system) {
          eval-nixos-live = pkgs.runCommand "eval-nixos-live" { } ''
            printf '%s\n' ${builtins.unsafeDiscardStringContext self.nixosConfigurations.live.config.system.build.toplevel.drvPath} > $out
          '';
        }
      );
      formatter = pkgsFor ({ pkgs-unstable, ... }: pkgs-unstable.nixfmt-tree);
    };
}
