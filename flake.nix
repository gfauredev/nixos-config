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
      inherit (nixpkgs) lib;
      systems = [
        "x86_64-linux" # 64-bit Intel/AMD Linux
        # "riscv64-linux" # 64-bit RISC-V Linux
        # "aarch64-linux" # 64-bit ARM Linux
      ];
      unfreepkgs = [
        "gitbutler" # Functional Source License, Version 1.1, MIT Future License
        "steam" # Gaming
        "steam-original" # Gaming
        "steam-unwrapped" # Gaming
        "steam-run" # Gaming
        "7zz" # Unfree RAR module
        "uasm" # Unfree RAR module
      ];
      perSystem = lib.genAttrs systems (
        system:
        let
          unfreeConfig.allowUnfreePredicate = pkg: builtins.elem (lib.getName pkg) unfreepkgs;
        in
        {
          inherit system;
          pkgs = import nixpkgs {
            inherit system;
            config = unfreeConfig;
          };
          pkgs-unstable = import unstablepkgs {
            inherit system;
            config = unfreeConfig;
          };
        }
      );
      pkgsFor = f: lib.genAttrs systems (system: f perSystem.${system});
      user-def = import ./private/user.nix; # Common users configurations
      inherit (import ./lib { inherit lib; }) readScript;

      # Host inventory (generates both nixosConfigurations and homeConfigurations)
      hosts = {
        # Laptop: Griffin, a powerful flying creature
        griffin = {
          stateVersion = "25.05";
          system = "x86_64-linux";
          nixosModules = [
            ./system/griffin.nix
            lanzaboote.nixosModules.lanzaboote # Secure boot
            hardware.nixosModules.framework-12th-gen-intel # The laptop
          ];
          homeModule = ./home/griffin.nix;
          desktop = true;
        };
        # Laptop: Chimera, a flying creature
        chimera = {
          stateVersion = "26.05";
          system = "x86_64-linux";
          nixosModules = [
            ./system/chimera.nix
            lanzaboote.nixosModules.lanzaboote # Secure boot
          ];
          homeModule = ./home/chimera.nix;
          desktop = true;
        };
        # Server: Cerberus, a powerful creature with multiple heads
        cerberus = {
          stateVersion = "26.05";
          system = "x86_64-linux";
          nixosModules = [
            ./system/cerberus.nix
            lanzaboote.nixosModules.lanzaboote # Secure boot
          ];
          homeModule = ./home/cerberus.nix;
          desktop = false;
        };
      };
      live = {
        stateVersion = lib.trivial.release; # Dynamically follows active nixpkgs release
        system = "x86_64-linux";
      };

      mkSystem =
        host:
        lib.nixosSystem {
          modules = [
            {
              system.stateVersion = host.stateVersion;
              nixpkgs.pkgs = perSystem.${host.system}.pkgs;
            }
            { user-def = lib.mkDefault user-def; } # Example, overridden by private flake
            ./private/system # Example, overridden by private flake
          ]
          ++ host.nixosModules;
          specialArgs.pkgs-unstable = perSystem.${host.system}.pkgs-unstable;
        };

      mkHome =
        host: u:
        home-manager.lib.homeManagerConfiguration {
          inherit (perSystem.${host.system}) pkgs;
          extraSpecialArgs = {
            inherit (perSystem.${host.system}) pkgs-unstable;
            inherit nixpak;
          };
          modules = [
            { user = lib.mkDefault u; }
            { home.stateVersion = host.stateVersion; }
            host.homeModule
          ]
          ++ lib.optional host.desktop stylix.homeModules.stylix; # Colors & Fonts on desktops
        };

      typstSubmodules = [
        "cv"
        "letter"
        "lib"
        "polytech"
        "report"
        "slide"
      ];

      # Reusable flake check generator (shared by public flake and private wrapper flake)
      mkChecks =
        {
          root,
          nixosConfigurations,
          homeConfigurations,
          prunePaths ? map (dir: "home/module/typst/${dir}") typstSubmodules,
          gitleaksConfig ? ./.gitleaks.toml,
        }:
        let
          fs = lib.fileset;
          pruneSet = fs.unions (map (rel: fs.maybeMissing (root + "/${rel}")) prunePaths);
          allFiles = fs.difference root pruneSet;
          nixSrc = fs.toSource {
            inherit root;
            fileset = fs.intersection allFiles (fs.fileFilter (f: f.hasExt "nix") root);
          };
          shSrc = fs.toSource {
            inherit root;
            fileset = fs.intersection allFiles (fs.fileFilter (f: f.hasExt "sh") root);
          };
          allSrc = fs.toSource {
            inherit root;
            fileset = allFiles;
          };
        in
        pkgsFor (
          {
            system,
            pkgs,
            pkgs-unstable,
          }:
          let
            nixosEvals = lib.mapAttrs' (
              hostName: cfg:
              lib.nameValuePair "eval-nixos-${hostName}" (
                pkgs.runCommand "eval-nixos-${hostName}" { } ''
                  printf '%s\n' ${builtins.unsafeDiscardStringContext cfg.config.system.build.toplevel.drvPath} > $out
                ''
              )
            ) (lib.filterAttrs (_: cfg: cfg.pkgs.stdenv.hostPlatform.system == system) nixosConfigurations);

            homeEvals = lib.mapAttrs' (
              homeName: cfg:
              let
                safeName = builtins.replaceStrings [ "@" ] [ "-" ] homeName;
              in
              lib.nameValuePair "eval-home-${safeName}" (
                pkgs.runCommand "eval-home-${safeName}" { } ''
                  printf '%s\n' ${builtins.unsafeDiscardStringContext cfg.activationPackage.drvPath} > $out
                ''
              )
            ) (lib.filterAttrs (_: cfg: cfg.pkgs.stdenv.hostPlatform.system == system) homeConfigurations);
          in
          {
            formatting = pkgs.runCommand "check-nixfmt" { nativeBuildInputs = [ pkgs-unstable.nixfmt ]; } ''
              find ${nixSrc} -name '*.nix' -exec nixfmt --check {} +
              touch $out
            '';
            shellcheck = pkgs.runCommand "check-shellcheck" { nativeBuildInputs = [ pkgs.shellcheck ]; } ''
              find ${shSrc} -name '*.sh' -print0 | xargs -0 -r shellcheck -s sh
              touch $out
            '';
            statix = pkgs.runCommand "check-statix" { nativeBuildInputs = [ pkgs.statix ]; } ''
              statix check ${nixSrc}
              touch $out
            '';
            deadnix = pkgs.runCommand "check-deadnix" { nativeBuildInputs = [ pkgs.deadnix ]; } ''
              find ${nixSrc} -name '*.nix' -exec deadnix --fail {} +
              touch $out
            '';
            gitleaks = pkgs.runCommand "check-gitleaks" { nativeBuildInputs = [ pkgs.gitleaks ]; } ''
              gitleaks dir --no-banner --config ${gitleaksConfig} ${allSrc}
              touch $out
            '';
          }
          // nixosEvals
          // homeEvals
        );
    in
    {
      # Helpers exported for private wrapper flakes
      lib = {
        inherit mkChecks;
        mkHomeForHost = hostName: u: mkHome hosts.${hostName} u;
      };

      # NixOS config, enable: `nixos-rebuild --flake .#hostname` as root
      nixosConfigurations = (lib.mapAttrs (_: mkSystem) hosts) // {
        # NixOS live (install) ISO image, build with `nix build` thanks to default package
        live = mkSystem {
          inherit (live) stateVersion system;
          nixosModules = [
            "${nixpkgs}/nixos/modules/installer/cd-dvd/installation-cd-minimal.nix"
            ./system/live.nix
            { environment.etc.nix-flake.source = lib.mkDefault self; } # Include this repo
          ];
        };
      };
      packages.x86_64-linux.default = self.nixosConfigurations.live.config.system.build.isoImage;

      # home-manager config, enable: `home-manager --flake .#username@hostname`
      homeConfigurations = builtins.listToAttrs (
        lib.concatLists (
          lib.mapAttrsToList (
            hostName: host:
            map (u: {
              name = "${u.name}@${hostName}";
              value = mkHome host u;
            }) (builtins.attrValues user-def.users-extended)
          ) hosts
        )
      );

      # This configuration’s development shell (editor LSPs/formatters live in home/module/editor)
      devShells = pkgsFor (
        {
          system,
          pkgs,
          ...
        }:
        {
          default = pkgs.mkShell {
            packages = with pkgs; [
              brightnessctl # Emergency brightness control
              cachix # CLI for Nix binary cache
              home-manager.packages.${system}.default
              libinput # Input debugging
              keyd # Input debugging
              lpac # Manage eSIMs in a chip (eUICC LPA)
              nvme-cli # NVMe utilities
              sbctl # SecureBoot key manager, used for install with Lanzaboote
              statix # Nix linter
              deadnix # Unused Nix binding detector
              lynis # System security auditing TODO flake checks
              vulnix # NixOS vulnerability scanner TODO flake checks
              ulid # Universally Unique Lexicographically Sortable Identifier generator
              wev # Evaluate inputs sent to wayland to debug
              # "Configuration" scripts
              (writeShellApplication {
                name = "fingerprints-enroll";
                runtimeInputs = [
                  coreutils
                  fprintd
                ];
                text = readScript ./script/fingerprints-enroll.sh;
              })
              (writeShellApplication {
                name = "hyprunlock";
                runtimeInputs = [ hyprland ];
                text = readScript ./script/hyprunlock.sh;
              })
              (writeShellApplication {
                name = "usbunguard";
                runtimeInputs = [
                  coreutils
                  usbguard
                ];
                text = readScript ./script/usbunguard.sh;
              })
            ];
          };
        }
      );

      checks = mkChecks {
        root = ./.;
        inherit (self) nixosConfigurations homeConfigurations;
      };
      formatter = pkgsFor ({ pkgs-unstable, ... }: pkgs-unstable.nixfmt-tree);
    };
}
