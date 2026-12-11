{
  description = "Guilhem Fauré’s NixOS and Home-manager Configurations";
  inputs = {
    nixpkgs.url = "github:nixos/nixpkgs/nixos-26.11"; # NixOS Stable
    unstablepkgs.url = "github:nixos/nixpkgs/nixos-unstable"; # NixOS Unstable
    home-manager.url = "github:nix-community/home-manager/release-26.11";
    home-manager.inputs.nixpkgs.follows = "nixpkgs"; # Follow NixOS Stable
    lanzaboote.url = "github:nix-community/lanzaboote/v1.2.0"; # Secure Boot
    lanzaboote.inputs.nixpkgs.follows = "nixpkgs"; # Follow NixOS Stable
    hardware.url = "github:NixOS/nixos-hardware/master"; # Hardware Configs
    hardware.inputs.nixpkgs.follows = "nixpkgs"; # Follow NixOS Stable
    nixpak.url = "github:nixpak/nixpak"; # Declarative bubblewrap (sandboxing)
    nixpak.inputs.nixpkgs.follows = "nixpkgs"; # Follow NixOS Stable
    stylix.url = "github:danth/stylix/release-26.11"; # Color themes & fonts
    stylix.inputs.nixpkgs.follows = "nixpkgs"; # Follow NixOS Stable
    impermanence = {
      url = "github:nix-community/impermanence"; # Opt-in root persistence
      inputs = {
        nixpkgs.follows = "nixpkgs"; # Follow NixOS Stable
        home-manager.follows = "home-manager"; # Follow Home Manager
      };
    };
    vicinae-extensions = {
      url = "github:vicinaehq/extensions/ca74eede9a778a9373c8f5fd221b0a5026dcd1ef"; # Pinned with npmDepsHash in vicinae/default.nix
      flake = false;
    };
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
      impermanence,
      vicinae-extensions,
    }:
    let
      inherit (nixpkgs) lib;
      systems = [ "x86_64-linux" ]; # 64-bit Intel/AMD Linux
      unfreepkgs = [
        "antigravity-cli" # Coding agent CLI (home/module/ai.nix)
        "claude-code" # Coding agent CLI (home/module/ai.nix)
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
            impermanence.nixosModules.impermanence # Opt-in root persistence
            lanzaboote.nixosModules.lanzaboote # Secure boot
            hardware.nixosModules.framework-12th-gen-intel # The laptop
          ];
          homeModule = ./home/griffin.nix;
          desktop = true;
        };
        # Laptop: Chimera, a flying creature
        chimera = {
          stateVersion = "26.11";
          system = "x86_64-linux";
          nixosModules = [
            ./system/chimera.nix
            impermanence.nixosModules.impermanence # Opt-in root persistence
            lanzaboote.nixosModules.lanzaboote # Secure boot
          ];
          homeModule = ./home/chimera.nix;
          desktop = true;
        };
        # Server: Cerberus, a powerful creature with multiple heads
        cerberus = {
          stateVersion = "26.11";
          system = "x86_64-linux";
          nixosModules = [
            ./system/cerberus.nix
            impermanence.nixosModules.impermanence # Opt-in root persistence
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

      allHosts = hosts // {
        # NixOS live (install) ISO image, build with `nix build` thanks to default package
        live = {
          inherit (live) stateVersion system;
          nixosModules = [
            "${nixpkgs}/nixos/modules/installer/cd-dvd/installation-cd-minimal.nix"
            ./system/live.nix
            { environment.etc.nix-flake.source = lib.mkDefault self; } # Include this repo
          ];
        };
      };

      mkSystem =
        {
          host,
          userDef ? user-def,
          extraModules ? [
            ./private/system
            # Public flake example omits sops-nix; real private flakes pass their own extraModules with sops-nix hashedPasswordFile
            { users.allowNoPasswordLogin = lib.mkDefault true; }
          ],
        }:
        lib.nixosSystem {
          modules = [
            {
              system.stateVersion = host.stateVersion;
              nixpkgs.pkgs = perSystem.${host.system}.pkgs;
              user-def = userDef;
            }
          ]
          ++ host.nixosModules
          ++ extraModules;
          specialArgs.pkgs-unstable = perSystem.${host.system}.pkgs-unstable;
        };

      mkHome =
        host: u:
        home-manager.lib.homeManagerConfiguration {
          inherit (perSystem.${host.system}) pkgs;
          extraSpecialArgs = {
            inherit (perSystem.${host.system}) pkgs-unstable;
            inherit nixpak vicinae-extensions;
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
            systemNixosConfigs = lib.filterAttrs (
              _: cfg: cfg.pkgs.stdenv.hostPlatform.system == system
            ) nixosConfigurations;
            systemHomeConfigs = lib.filterAttrs (
              _: cfg: cfg.pkgs.stdenv.hostPlatform.system == system
            ) homeConfigurations;

            nixosEvals = lib.mapAttrs' (
              hostName: cfg:
              lib.nameValuePair "eval-nixos-${hostName}" (
                pkgs.runCommand "eval-nixos-${hostName}" { } ''
                  printf '%s\n' ${builtins.unsafeDiscardStringContext cfg.config.system.build.toplevel.drvPath} > $out
                ''
              )
            ) systemNixosConfigs;

            # Synthetic evaluations exercising opt-in private branches (trusted-networks, SMB3, torrent.interface, server OpenSSH)
            syntheticNixosConfigs =
              lib.optionalAttrs (systemNixosConfigs ? griffin) {
                griffin-trusted-networks = systemNixosConfigs.griffin.extendModules {
                  modules = [
                    {
                      trusted-networks = {
                        uuids = lib.mkForce [ "550e8400-e29b-41d4-a716-446655440000" ];
                        subnets = lib.mkForce [
                          "fd00::/8"
                          "192.0.2.0/24"
                        ];
                        interfaces = lib.mkForce [ "wg0" ];
                      };
                      services.samba.enable = true;
                      torrent.interface = "wg0-mullvad";
                    }
                  ];
                };
              }
              // lib.optionalAttrs (systemNixosConfigs ? cerberus) {
                cerberus-openssh = systemNixosConfigs.cerberus.extendModules {
                  modules = [
                    {
                      services = {
                        openssh.enable = true;
                        samba.enable = true;
                        qbittorrent.serverConfig.BitTorrent.Session.DefaultSavePath = "/srv/torrents";
                      };
                      torrent.interface = "wg0-mullvad";
                    }
                  ];
                };
              };

            syntheticEvals = lib.mapAttrs' (
              hostName: cfg:
              lib.nameValuePair "eval-nixos-${hostName}" (
                pkgs.runCommand "eval-nixos-${hostName}" { } ''
                  printf '%s\n' ${builtins.unsafeDiscardStringContext cfg.config.system.build.toplevel.drvPath} > $out
                ''
              )
            ) syntheticNixosConfigs;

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
            ) systemHomeConfigs;

            # Pure declarative security invariant audit across every NixOS host
            auditHost =
              hostName: cfg:
              let
                c = cfg.config;
                isLive = hostName == "live";
                check = cond: msg: lib.optional (!cond) "${hostName}: ${msg}";
                sysctl = c.boot.kernel.sysctl;
              in
              check (!c.users.mutableUsers) "users.mutableUsers must be false"
              ++ check (
                c.security.sudo-rs.enable && !c.security.sudo.enable
              ) "security.sudo-rs must replace legacy security.sudo"
              ++ check ((sysctl."kernel.kptr_restrict" or 0) == 2) "kernel.kptr_restrict must be 2"
              ++ check ((sysctl."kernel.dmesg_restrict" or 0) == 1) "kernel.dmesg_restrict must be 1"
              ++ check ((sysctl."kernel.yama.ptrace_scope" or 0) >= 1) "kernel.yama.ptrace_scope must be >= 1"
              ++ check (
                (sysctl."kernel.unprivileged_bpf_disabled" or 0) == 1
              ) "kernel.unprivileged_bpf_disabled must be 1"
              ++ check ((sysctl."net.core.bpf_jit_harden" or 0) == 2) "net.core.bpf_jit_harden must be 2"
              ++ check ((sysctl."kernel.kexec_load_disabled" or 0) == 1) "kernel.kexec_load_disabled must be 1"
              ++ check ((sysctl."fs.suid_dumpable" or 1) == 0) "fs.suid_dumpable must be 0"
              ++ check ((sysctl."dev.tty.legacy_tiocsti" or 1) == 0) "dev.tty.legacy_tiocsti must be 0"
              ++ check (
                (c.services.resolved.settings.Resolve.LLMNR or true) == false
              ) "systemd-resolved LLMNR must be disabled"
              ++ check (
                (c.services.resolved.settings.Resolve.MulticastDNS or true) == false
              ) "systemd-resolved MulticastDNS must be disabled"
              ++ lib.optionals (!isLive) (
                check (c.nix.settings.trusted-users == [ "root" ]) "nix.settings.trusted-users must only allow root"
                ++ check (
                  c.users.users.root.hashedPassword == null && c.users.users.root.password == null
                ) "root login password must be disabled"
                ++ check c.networking.firewall.enable "networking.firewall must be enabled"
                ++ check (
                  c.networking.firewall.checkReversePath == "loose"
                ) "networking.firewall.checkReversePath must be loose for WireGuard/VPN compatibility"
                ++ check (lib.hasInfix "wg*" c.networking.firewall.extraReversePathFilterRules) "networking.firewall.extraReversePathFilterRules must allow VPN tunnel interfaces"
                ++ check (
                  c.environment.etc ? "request-key.conf"
                ) "environment.etc.\"request-key.conf\" must configure CIFS kernel upcalls"
                ++ check (!c.boot.loader.systemd-boot.editor) "systemd-boot editor must be disabled"
                ++ lib.optionals c.boot.lanzaboote.enable (
                  check (!(c.boot.lanzaboote.settings.editor or true)) "Lanzaboote boot entry editor must be disabled"
                )
                ++ lib.optionals c.services.openssh.enable (
                  check (
                    (c.services.openssh.settings.PasswordAuthentication or true) == false
                  ) "SSH PasswordAuthentication must be false"
                  ++ check (
                    (c.services.openssh.settings.PermitRootLogin or "yes") == "no"
                  ) "SSH PermitRootLogin must be no"
                )
                ++ lib.optionals c.services.avahi.enable (
                  check (!c.services.avahi.openFirewall) "services.avahi.openFirewall must be false"
                )
                ++ lib.optionals c.services.samba.enable (
                  check (!c.services.samba.openFirewall) "services.samba.openFirewall must be false"
                  ++ check (!c.services.samba.nmbd.enable) "services.samba.nmbd must be disabled"
                  ++ check (
                    (c.services.samba.settings.global."server min protocol" or "") == "SMB3"
                  ) "Samba server min protocol must be SMB3"
                  ++ check (
                    (c.services.samba.settings.global."smb encrypt" or "") == "required"
                  ) "Samba smb encrypt must be required"
                  ++ lib.optionals c.isServer (
                    check (lib.hasInfix "445" c.networking.firewall.extraInputRules) "Server with Samba enabled must allow TCP/445 on LAN in extraInputRules"
                  )
                )
                ++ lib.optionals c.services.qbittorrent.enable (
                  check (
                    (c.services.qbittorrent.serverConfig.Preferences.WebUI.Address or "") == "127.0.0.1"
                  ) "qBittorrent WebUI must bind strictly to 127.0.0.1"
                  ++ check (
                    (c.services.qbittorrent.serverConfig.Preferences.WebUI.LocalHostAuth or false) == true
                  ) "qBittorrent WebUI LocalHostAuth must be enabled"
                  ++ check (builtins.elem "nftables.service" (
                    c.systemd.services.qbittorrent.bindsTo or [ ]
                  )) "qBittorrent must bind fail-closed to nftables.service"
                  ++ lib.optionals (c.torrent.interface != null) (
                    check (
                      (c.services.qbittorrent.serverConfig.BitTorrent.Session.Interface or "") == c.torrent.interface
                    ) "qBittorrent must bind BitTorrent.Session.Interface to torrent.interface"
                  )
                )
                ++ lib.optionals c.services.languagetool.enable (
                  check (!c.services.languagetool.public) "LanguageTool must not be public"
                  ++ check (
                    (c.systemd.services.languagetool.serviceConfig.IPAddressDeny or "") == "any"
                  ) "LanguageTool must set IPAddressDeny = any"
                )
                ++ lib.optionals c.services.caddy.enable (
                  check (
                    (c.systemd.services.caddy.serviceConfig.IPAddressDeny or "") == "any"
                  ) "Caddy local proxy must set IPAddressDeny = any"
                )
                ++ lib.optionals c.services.autobrr.enable (
                  check (
                    (c.systemd.services.autobrr.serviceConfig.StateDirectoryMode or "") == "0700"
                  ) "Autobrr must set StateDirectoryMode = 0700"
                  ++ check (builtins.elem "nftables.service" (
                    c.systemd.services.autobrr.bindsTo or [ ]
                  )) "Autobrr must bind fail-closed to nftables.service"
                )
                ++ check (builtins.elem "/share/fish" (
                  c.environment.pathsToLink or [ ]
                )) "environment.pathsToLink must include /share/fish for completion discovery"
                ++ check (builtins.elem "https://gfauredev.cachix.org" (
                  c.nix.settings.extra-substituters or [ ]
                )) "nix.settings.extra-substituters must include https://gfauredev.cachix.org"
                ++ check (builtins.elem "nix-community.cachix.org-1:mB9FSh9qf2dCimDSUo8Zy7bkq5CX+/rkCWyvRCYg3Fs=" (
                  c.nix.settings.extra-trusted-public-keys or [ ]
                )) "nix.settings.extra-trusted-public-keys must trust gfauredev upstream nix-community key"
                ++ check (
                  c.programs.nh.enable && c.programs.nh.clean.enable && !c.nix.gc.automatic
                ) "machines must enable programs.nh with nh clean replacing nix.gc.automatic"
                ++ lib.optionals (c.filesystem.impermanence.enable or false) (
                  check (
                    (c.fileSystems.${c.filesystem.impermanence.persistPath}.neededForBoot or false) == true
                  ) "impermanence persist mount must set neededForBoot = true"
                  ++ check (
                    c.boot.initrd.systemd.services ? btrfs-wipe-root
                  ) "impermanence must define initrd btrfs-wipe-root service"
                  ++ check (
                    !(builtins.any (d: (if builtins.isAttrs d then d.directory else d) == "/home") (
                      c.environment.persistence.${c.filesystem.impermanence.persistPath}.directories or [ ]
                    ))
                  ) "impermanence must target / and not manage /home"
                )
                ++ lib.optionals ((c.services.logind.settings.Login.HandlePowerKey or "") == "suspend") (
                  check (
                    (c.services.logind.settings.Login.PowerKeyIgnoreInhibited or false) == true
                  ) "PC must set PowerKeyIgnoreInhibited = true so single power press suspends"
                  ++ check (
                    !c.services.keyd.enable && c.services.kanata.enable
                  ) "PC must disable keyd and enable kanata"
                  ++ check (lib.hasInfix "Power Button" (
                    c.services.kanata.keyboards.default.extraDefCfg or ""
                  )) "Kanata must exclude Power Button so systemd-logind handles power presses"
                )
                ++ lib.optionals (c.services.nym-vpnd.enable or false) (
                  check (lib.hasInfix "nym*" c.networking.firewall.extraReversePathFilterRules) "firewall extraReversePathFilterRules must allow nym* tunnel interfaces"
                  ++ check (c.systemd.services ? nym-vpnd) "services.nym-vpnd must define systemd service nym-vpnd"
                )
                ++ lib.optionals ((c.services.logind.settings.Login.HandleLidSwitch or "") == "suspend") (
                  check c.services.acpid.enable "laptop must enable services.acpid for inhibitor-proof lid-close locking"
                  ++ check (
                    c.services.acpid.handlers ? lid-close-lock
                  ) "laptop must define services.acpid.handlers.lid-close-lock"
                )
              )
              ++ lib.optionals isLive (
                check (
                  !c.security.sudo-rs.wheelNeedsPassword
                ) "Live ISO must set security.sudo-rs.wheelNeedsPassword = false"
              );

            # Declarative security invariants across Home Manager configurations
            auditHome =
              homeName: cfg:
              let
                c = cfg.config;
                check = cond: msg: lib.optional (!cond) "${homeName}: ${msg}";
              in
              lib.optionals (c.services.syncthing.enable && c.services.syncthing.settings != { }) (
                check (
                  (c.systemd.user.services.syncthing.Install.WantedBy or [ ]) == [ ]
                ) "syncthing.service must not auto-start on default.target"
                ++ check (
                  (c.systemd.user.services.syncthing-init.Install.WantedBy or [ ]) == [ "syncthing.service" ]
                ) "syncthing-init.service must only be wanted by syncthing.service"
              )
              ++ lib.optionals (c.services.activitywatch.enable && c.services.activitywatch.watchers ? awatcher) (
                check (
                  (c.systemd.user.services.activitywatch-watcher-awatcher.Install.WantedBy or [ ]) == [
                    "graphical-session.target"
                  ]
                ) "activitywatch-watcher-awatcher.service must be wanted by graphical-session.target"
                ++ check (
                  c.xdg.configFile ? "awatcher/config.toml"
                ) "awatcher config must be written to ~/.config/awatcher/config.toml"
              )
              ++ lib.optionals (c ? stylix && c.stylix.enable) (
                check ((c.gtk.theme.name or "") == "adw-gtk3-dark") "desktop GTK theme must be adw-gtk3-dark"
                ++ check (
                  (c.dconf.settings."org/gnome/desktop/interface".color-scheme or "") == "prefer-dark"
                ) "desktop dconf color-scheme must be prefer-dark"
                ++ check (
                  (c.qt.platformTheme.name or null) == "qtct"
                ) "desktop Qt platformTheme must be enabled (qtct)"
              )
              ++ lib.optionals (c.programs.firefox.enable or false) (
                check (
                  (c.programs.firefox.policies.Preferences."browser.taskbarTabs.enabled" or false) == true
                ) "Firefox Taskbar Tabs must be enabled"
              )
              ++ lib.optionals (c.programs.carapace.enable or false) (
                check (
                  c.xdg.configFile ? "carapace/specs/nft.yaml"
                ) "Carapace nft.yaml completion spec must be installed"
              )
              ++ check (c.programs.nh.enable or false) "Home Manager must enable programs.nh";

            securityFailures = lib.concatLists (
              lib.mapAttrsToList auditHost (systemNixosConfigs // syntheticNixosConfigs)
              ++ lib.mapAttrsToList auditHome systemHomeConfigs
            );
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
            trivy-secrets = pkgs.runCommand "check-trivy-secrets" { nativeBuildInputs = [ pkgs.trivy ]; } ''
              trivy fs --scanners secret --offline-scan --skip-version-check --disable-telemetry \
                --cache-dir "$TMPDIR/trivy-cache" --exit-code 1 ${allSrc}
              touch $out
            '';
            security-audit = pkgs.runCommand "check-security-audit" { } (
              if securityFailures == [ ] then
                ''
                  echo "All declarative NixOS security invariants passed."
                  touch $out
                ''
              else
                ''
                  printf 'Declarative security audit failed:\n%s\n' ${
                    lib.escapeShellArg (lib.concatStringsSep "\n" (map (f: "  - " + f) securityFailures))
                  } >&2
                  exit 1
                ''
            );
          }
          // nixosEvals
          // syntheticEvals
          // homeEvals
        );
    in
    {
      # Helpers exported for private wrapper flakes
      lib = {
        inherit mkChecks;
        mkSystemForHost =
          hostName:
          {
            user-def,
            extraModules ? [ ],
          }:
          mkSystem {
            host = allHosts.${hostName};
            userDef = user-def;
            inherit extraModules;
          };
        mkHomeForHost = hostName: u: mkHome hosts.${hostName} u;
      };

      # NixOS config, enable: `nixos-rebuild --flake .#hostname` as root
      nixosConfigurations = lib.mapAttrs (_: host: mkSystem { inherit host; }) allHosts;
      packages = pkgsFor (
        {
          system,
          pkgs,
          ...
        }:
        {
          inherit (pkgs) trivy vulnix;
        }
        // lib.optionalAttrs (system == "x86_64-linux") {
          default = self.nixosConfigurations.live.config.system.build.isoImage;
          nym-vpn-core = pkgs.callPackage ./package/nym-vpn-core.nix { };
          nym-vpn-app = pkgs.callPackage ./package/nym-vpn-app.nix { };
          nym-wallet = pkgs.callPackage ./package/nym-wallet.nix { };
        }
      );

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
          pkgs-unstable,
        }:
        {
          default = pkgs.mkShell {
            packages = with pkgs; [
              brightnessctl # Emergency brightness control
              cachix # CLI for Nix binary cache
              home-manager.packages.${system}.default
              libinput # Input debugging
              kanata # Input remapping & debugging
              lpac # Manage eSIMs in a chip (eUICC LPA)
              mkpasswd # Generate yescrypt/sha512 password hashes for sops-nix
              nh # Nix CLI helper
              nvme-cli # NVMe utilities
              sbctl # SecureBoot key manager, used for install with Lanzaboote
              sops # Edit SOPS-encrypted secrets for private flake
              pre-commit # Git pre-commit hook runner
              pkgs-unstable.nixfmt # Nix formatter (used by .pre-commit-config.yaml)
              shellcheck # Shell linter (used by .pre-commit-config.yaml)
              gitleaks # Secret scanner (used by .pre-commit-config.yaml)
              statix # Nix linter
              deadnix # Unused Nix binding detector
              lynis # Live system security auditing (run `sudo lynis audit system` on target host)
              vulnix # NixOS CVE vulnerability scanner (also runs in CI)
              trivy # Secret, IaC & vulnerability scanner (offline secret check + CI full scan)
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
                runtimeInputs = [
                  coreutils
                  gawk
                  hyprland
                ];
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
