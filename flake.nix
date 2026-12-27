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
    disko.url = "github:nix-community/disko"; # Declarative partitioning
    disko.inputs.nixpkgs.follows = "nixpkgs"; # Follow NixOS Stable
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
    sops-nix.url = "github:Mic92/sops-nix"; # Encrypted secrets management
    sops-nix.inputs.nixpkgs.follows = "nixpkgs"; # Follow NixOS Stable
    vicinae-extensions = {
      url = "github:vicinaehq/extensions"; # Locked in flake.lock, updated with the other inputs (no npm hash)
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
      disko,
      hardware,
      nixpak,
      stylix,
      impermanence,
      sops-nix,
      vicinae-extensions,
    }:
    let
      inherit (nixpkgs) lib;
      systems = [ "x86_64-linux" ]; # 64-bit Intel/AMD Linux
      unfreePkgs = [
        "antigravity-cli" # Coding agent CLI (home/module/ai.nix)
        "claude-code" # Coding agent CLI (home/module/ai.nix)
        "steam" # Gaming
        "steam-original" # Gaming
        "steam-unwrapped" # Gaming
        "steam-run" # Gaming
        "7zz" # Unfree RAR module
        "uasm" # Unfree RAR module
      ];
      insecurePkgs = [
        "radicle-node-1.10.3" # I don’t use Radicle for private repos
      ];
      perSystem = lib.genAttrs systems (
        system:
        let
          pkgsConfig = {
            allowUnfreePredicate = pkg: builtins.elem (lib.getName pkg) unfreePkgs;
            permittedInsecurePackages = insecurePkgs;
          };
          nhOverlay = _: prev: {
            # FIX NixOS/nixpkgs#598216: nh 4.5.2 ships a Nushell vendor autoload
            # completer using the deprecated `{|spans| ...}` signature (Nushell >= 0.116)
            nh = prev.symlinkJoin {
              inherit (prev.nh) pname version meta;
              paths = [ prev.nh ];
              postBuild = ''
                f="$out/share/nushell/vendor/autoload/nh.nu"
                if [ -e "$f" ] && grep -q '{|spans|' "$f"; then
                  rm "$f"
                  cp ${./package/nh-completer.nu} "$f"
                fi
              '';
            };
          };
        in
        {
          inherit system;
          pkgs = import nixpkgs {
            inherit system;
            overlays = [ nhOverlay ];
            config = pkgsConfig;
          };
          pkgs-unstable = import unstablepkgs {
            inherit system;
            config = pkgsConfig;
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
          stateVersion = "26.11";
          system = "x86_64-linux";
          nixosModules = [
            ./system/griffin.nix
            impermanence.nixosModules.impermanence # Opt-in root persistence
            lanzaboote.nixosModules.lanzaboote # Secure boot
            disko.nixosModules.disko # Declarative partitioning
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
            disko.nixosModules.disko # Declarative partitioning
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
            disko.nixosModules.disko # Declarative partitioning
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
            # Public flake example sets no secrets.sopsFile; real private flakes set it (system/module/sops.nix) for hashedPasswordFile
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
            sops-nix.nixosModules.sops # Inert until secrets.sopsFile is set (system/module/sops.nix)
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
            sops-nix.homeManagerModules.sops # Inert until secrets.sopsFile is set (home/module/sops.nix)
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
            fileset = fs.intersection allFiles (fs.fileFilter (f: f.hasExt "sh" || f.hasExt "bash") root);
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

            # Synthetic evaluations exercising opt-in private branches (trusted-networks, impermanence + SOPS + network secrets, SMB3, torrent.interface, account DNS, server OpenSSH)
            # mkOverride 900: beats module mkDefaults, yields to the private configurations mkChecks also extends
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
                      services.samba.enable = lib.mkOverride 900 true;
                      torrent.interface = lib.mkOverride 900 "wg0-mullvad";
                      # Account-tied DNS set privately (private/system/default.nix)
                      dns.upstreams.filtered = lib.mkOverride 900 [
                        "https://dns.nextdns.io/abc123/dns-query"
                        "tcp-tls:abc123.dns.nextdns.io"
                      ];
                    }
                  ];
                };
                griffin-impermanence = systemNixosConfigs.griffin.extendModules {
                  modules = [
                    {
                      filesystem.impermanence.enable = lib.mkForce true;
                      secrets.sopsFile = lib.mkOverride 900 ./private/secret/secret.yaml; # Example SOPS file
                      # Automatic NetworkManager secrets via per-profile `secret` (system/module/sops.nix)
                      networking.networkmanager.ensureProfiles.profiles = {
                        home-wifi = {
                          trusted = true;
                          secret = "wifi";
                          connection = {
                            id = "Home Wi-Fi";
                            type = "wifi";
                          };
                          wifi.ssid = "Home Wi-Fi";
                        };
                        edunet = {
                          secret = "802-1x";
                          connection = {
                            id = "eduroam";
                            type = "wifi";
                          };
                          wifi.ssid = "eduroam";
                          "802-1x" = {
                            eap = "ttls";
                            identity = "user@example.edu";
                            phase2-auth = "pap";
                            domain-suffix-match = "example.edu";
                          };
                        };
                      };
                    }
                  ];
                };
              }
              // lib.optionalAttrs (systemNixosConfigs ? cerberus) {
                cerberus-openssh = systemNixosConfigs.cerberus.extendModules {
                  modules = [
                    {
                      services = {
                        openssh.enable = lib.mkOverride 900 true;
                        samba.enable = lib.mkOverride 900 true;
                      };
                      torrent.interface = lib.mkOverride 900 "wg0-mullvad";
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

            # Synthetic home evaluations exercising opt-in private branches (SOPS + Radicle identity + private repo pull)
            syntheticHomeConfigs =
              let
                griffinHome = lib.findFirst (lib.hasSuffix "@griffin") null (lib.attrNames systemHomeConfigs);
              in
              lib.optionalAttrs (griffinHome != null) {
                "${griffinHome}-sops-radicle" = systemHomeConfigs.${griffinHome}.extendModules {
                  modules = [
                    {
                      location.remote.private = lib.mkOverride 900 "git@example.com:user/nix.git";
                      secrets = {
                        sopsFile = lib.mkOverride 900 ./private/secret/secret.yaml; # Example SOPS file
                        radicle.enable = lib.mkOverride 900 true;
                      };
                      services.syncthing.guiCredentials = lib.mkOverride 900 {
                        username = "gf";
                        passwordFile = "/run/user/1000/secrets/syncthing/gui"; # Example path, see private/home/gf.nix
                      };
                    }
                  ];
                };
              };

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
            ) (systemHomeConfigs // syntheticHomeConfigs);

            # Declarative configuration audits, one flake check per semantic module (check/nixos, check/home)
            audits = import ./check { inherit lib pkgs; } {
              nixosConfigs = systemNixosConfigs // syntheticNixosConfigs;
              homeConfigs = systemHomeConfigs // syntheticHomeConfigs;
            };
          in
          {
            formatting = pkgs.runCommand "check-nixfmt" { nativeBuildInputs = [ pkgs-unstable.nixfmt ]; } ''
              find ${nixSrc} -name '*.nix' -exec nixfmt --check {} +
              touch $out
            '';
            shellcheck = pkgs.runCommand "check-shellcheck" { nativeBuildInputs = [ pkgs.shellcheck ]; } ''
              find ${shSrc} -name '*.sh' -print0 | xargs -0 -r shellcheck -s sh
              find ${shSrc} -name '*.bash' -print0 | xargs -0 -r shellcheck -s bash
              touch $out
            '';
            shfmt = pkgs.runCommand "check-shfmt" { nativeBuildInputs = [ pkgs.shfmt ]; } ''
              find ${shSrc} \( -name '*.sh' -o -name '*.bash' \) -print0 | xargs -0 -r shfmt -i 2 -d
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
            trivy-secrets = pkgs.runCommand "check-trivy-secrets" { nativeBuildInputs = [ pkgs.trivy ]; } ''
              trivy fs --scanners secret --offline-scan --skip-version-check --disable-telemetry \
                --cache-dir "$TMPDIR/trivy-cache" --exit-code 1 ${allSrc}
              touch $out
            '';
            # Real harper-ls behind the filter wrapping it in Helix (home/module/editor/helix)
            harper-lang-filter =
              pkgs.runCommand "check-harper-lang-filter"
                {
                  nativeBuildInputs = [
                    pkgs.harper
                    pkgs.python3
                    (import ./lib/script.nix { inherit lib pkgs; }).harperLangFilter
                  ];
                }
                ''
                  export HOME="$TMPDIR"
                  timeout 120 python3 ${./check/script/harper-lang-filter.py}
                  touch $out
                '';
          }
          # GitHub Actions security & syntax audits (template injection, permissions, invalid expressions, embedded shellcheck)
          // lib.optionalAttrs (builtins.pathExists (root + "/.github/workflows")) {
            zizmor = pkgs.runCommand "check-zizmor" { nativeBuildInputs = [ pkgs.zizmor ]; } ''
              mkdir -p repo/.github # zizmor only collects workflows from a repository-shaped tree
              cp -r ${root + "/.github/workflows"} repo/.github/workflows
              zizmor --offline --no-progress repo
              touch $out
            '';
            actionlint =
              pkgs.runCommand "check-actionlint"
                {
                  nativeBuildInputs = [
                    pkgs.actionlint
                    pkgs.shellcheck
                  ];
                }
                ''
                  actionlint ${root + "/.github/workflows"}/*.yml
                  touch $out
                '';
          }
          # Prevent accidental duplicate nixpkgs instances in flake.lock (missing `.follows`)
          // lib.optionalAttrs (builtins.pathExists (root + "/flake.lock")) {
            flake-lock = pkgs.runCommand "check-flake-lock" { nativeBuildInputs = [ pkgs.jq ]; } ''
              dups=$(jq -r '
                (.nodes[.nodes.root.inputs.public // "root"].inputs | [.. | strings] | unique) as $rootRefs
                | .nodes
                | to_entries[]
                | select(.value.original.repo == "nixpkgs" and ((.key as $k | $rootRefs | index($k)) == null))
                | .key
              ' ${root + "/flake.lock"})
              if [ -n "$dups" ]; then
                printf 'Duplicate un-followed nixpkgs nodes in flake.lock:\n%s\n' "$dups" >&2
                exit 1
              fi
              touch $out
            '';
          }
          # Unit tests for the SemVer release tagging script
          // lib.optionalAttrs (builtins.pathExists (root + "/home/module/shell/script/release.sh")) {
            release-script =
              pkgs.runCommand "check-release-script"
                {
                  nativeBuildInputs = [
                    pkgs.coreutils
                    pkgs.git
                    pkgs.gnugrep
                  ];
                }
                ''
                  set -eu
                  rel=${root + "/home/module/shell/script/release.sh"}
                  export GIT_AUTHOR_NAME=test GIT_AUTHOR_EMAIL=test@example.com
                  export GIT_COMMITTER_NAME=test GIT_COMMITTER_EMAIL=test@example.com

                  for c in "fix: init|v0.0.1" "feat: init|v0.1.0" "feat(scope)!: init|v1.0.0"; do
                    msg=''${c%|*}
                    want=''${c#*|}
                    d="$TMPDIR/init-$want"
                    git init -q "$d"
                    git -C "$d" commit -q --allow-empty -m "$msg"
                    got=$(sh "$rel" -C "$d" --dry-run)
                    [ "$got" = "$want" ] || { echo "FAIL init $msg: got $got want $want" >&2; exit 1; }
                  done

                  r="$TMPDIR/prog"
                  git init -q "$r"
                  git -C "$r" commit -q --allow-empty -m "feat: start"
                  sh "$rel" -C "$r"
                  [ "$(git -C "$r" tag --points-at HEAD)" = "v0.1.0" ]
                  sh "$rel" -C "$r"
                  [ "$(git -C "$r" tag --points-at HEAD | wc -l)" -eq 1 ]

                  git -C "$r" tag live-iso-20261222-195327-deadbee
                  git -C "$r" commit -q --allow-empty -m "style: bare names"
                  sh "$rel" -C "$r"
                  [ "$(git -C "$r" tag --points-at HEAD)" = "v0.1.1" ]

                  git -C "$r" commit -q --allow-empty -m "feat(sops): secret option"
                  git -C "$r" commit -q --allow-empty -m "fix: typo"
                  sh "$rel" -C "$r"
                  [ "$(git -C "$r" tag --points-at HEAD)" = "v0.2.0" ]

                  git -C "$r" tag -a v0.9.0 -m v0.9.0
                  git -C "$r" tag -a v0.10.0 -m v0.10.0
                  git -C "$r" commit -q --allow-empty -m "docs: readme"
                  sh "$rel" -C "$r"
                  [ "$(git -C "$r" tag --points-at HEAD)" = "v0.10.1" ]

                  git -C "$r" commit -q --allow-empty -m "refactor(sops)!: rename"
                  sh "$rel" -C "$r"
                  [ "$(git -C "$r" tag --points-at HEAD)" = "v1.0.0" ]

                  git -C "$r" commit -q --allow-empty -m "chore: drop legacy" -m "BREAKING CHANGE: removed"
                  sh "$rel" -C "$r"
                  [ "$(git -C "$r" tag --points-at HEAD)" = "v2.0.0" ]
                  [ "$(git -C "$r" cat-file -t v2.0.0)" = "tag" ]

                  touch $out
                '';
          }
          # Unit tests for the root impermanence initrd script, on plain directories (stubbed mount & btrfs)
          // lib.optionalAttrs (builtins.pathExists (root + "/system/module/script/btrfs-wipe-root.sh")) {
            btrfs-wipe-root = pkgs.runCommand "check-btrfs-wipe-root" { } ''
              top="$TMPDIR/top"
              mkdir -p "$top/root/srv" "$top/old_roots/stale" "$top/old_roots/recent"
              echo data > "$top/root/srv/file"
              touch -d '45 days ago' "$top/root" # / unchanged for longer than the retention
              touch -d '40 days ago' "$top/old_roots/stale"
              touch -d '20 days ago' "$top/old_roots/recent"

              mount() { :; }
              umount() { :; }
              btrfs() {
                case "$2" in
                create) mkdir "$3" ;;
                delete) rm -r "$4" ;;
                *) return 1 ;;
                esac
              }
              export CRYPTROOT_DEVICE=/dev/null OLD_ROOTS_DAYS=30
              sed "s|/btrfs_tmp|$top|g" ${root + "/system/module/script/btrfs-wipe-root.sh"} > wipe.sh
              (. ./wipe.sh)

              fail() { echo "FAIL $1" >&2; exit 1; }
              [ -z "$(ls -A "$top/root")" ] || fail "the new root is not empty"
              [ "$(cat "$top"/old_roots/*/srv/file)" = data ] || fail "the root just archived was pruned"
              [ -e "$top/old_roots/recent" ] || fail "a recent archive was pruned"
              [ ! -e "$top/old_roots/stale" ] || fail "an old archive was kept"
              touch $out
            '';
          }
          # Unit tests for the workspace keys on Niri (stubbed niri)
          //
            lib.optionalAttrs (builtins.pathExists (root + "/home/module/wayland/niri/script/workspace.sh"))
              {
                niri-workspace = pkgs.runCommand "check-niri-workspace" { nativeBuildInputs = [ pkgs.jq ]; } ''
                  mkdir bin
                  cat > bin/niri <<'EOF'
                  #!/bin/sh
                  if [ "$2" = --json ]; then
                    cat "$STATE"
                  else
                    shift 2 # msg action
                    echo "$*" >> "$LOG"
                  fi
                  EOF
                  chmod +x bin/niri
                  export PATH="$PWD/bin:$PATH" STATE="$PWD/state" LOG="$PWD/log" PINNED="int dpp" LAUNCHER="echo launcher"
                  cat > state <<'EOF'
                  [
                    { "name": "int", "output": "eDP-1", "is_focused": true, "active_window_id": 1 },
                    { "name": "web", "output": "DP-1", "is_focused": false, "active_window_id": 2 },
                    { "name": "cli", "output": "DP-1", "is_focused": false, "active_window_id": null },
                    { "name": "dpp", "output": "DP-1", "is_focused": false, "active_window_id": null }
                  ]
                  EOF

                  expect() { # EXPECTED ARGS…: actions asked to Niri, separated by "; "
                    want="$1"
                    shift
                    : > log
                    sh ${root + "/home/module/wayland/niri/script/workspace.sh"} "$@"
                    got=$(paste -sd';' log | sed 's/;/; /g')
                    [ "$got" = "$want" ] || { echo "FAIL $*: got '$got' want '$want'" >&2; exit 1; }
                  }
                  expect "focus-workspace web" focus web "true a" "true b"
                  expect "spawn -- true b" focus int "true a" "true b"
                  expect "move-workspace-to-monitor --reference cli eDP-1; focus-workspace cli; spawn -- true a" \
                    focus cli "true a" "true b"
                  expect "focus-workspace dpp; spawn -- echo launcher" focus dpp "missing-command a" "true b"
                  expect "move-window-to-workspace web" move web
                  expect "move-workspace-to-monitor --reference cli eDP-1; move-window-to-workspace cli" move cli
                  expect "move-workspace-to-monitor-next" move int
                  touch $out
                '';
              }
          // audits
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
              pre-commit # Git hook runner (.pre-commit-config.yaml, installed by shellHook below)
              pkgs-unstable.nixfmt # Nix formatter (used by .pre-commit-config.yaml)
              shellcheck # Shell linter (used by .pre-commit-config.yaml)
              shfmt # Shell formatter (used by .pre-commit-config.yaml)
              actionlint # GitHub Actions workflow linter
              gitleaks # Secret scanner (pre-commit & pre-push hooks in .pre-commit-config.yaml, not in CI)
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
                  findutils
                  fprintd
                  systemd
                  (python3.withPackages (p: [ p.pygobject3 ]))
                ];
                runtimeEnv.GI_TYPELIB_PATH = lib.makeSearchPath "lib/girepository-1.0" [
                  libfprint
                  gusb.out
                  json-glib.out # GUsb typelib depends on Json-1.0
                  glib.out
                  gobject-introspection.out
                ];
                text = readScript ./script/fingerprints-enroll.sh;
              })
              (writeShellApplication {
                name = "chromium-extensions-update"; # Refresh pinned ungoogled-chromium extensions
                runtimeInputs = [
                  coreutils
                  curl
                  gnused
                  jq
                  openssl
                  unzip
                ];
                text = readScript ./home/module/web/script/chromium-extensions-update.sh;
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
                name = "nix-cache-export"; # Signed offline binary cache of all systems & homes (see README)
                runtimeInputs = [
                  coreutils
                  gnugrep
                  gnused
                  jq
                  nix
                ];
                text = readScript ./script/nix-cache-export.sh;
              })
              (import ./lib/script.nix { inherit lib pkgs; }).release # Tag HEAD with next SemVer version
              (writeShellApplication {
                name = "usbunguard";
                runtimeInputs = [
                  coreutils
                  usbguard
                ];
                text = readScript ./script/usbunguard.sh;
              })
            ];
            # Install the Git hooks of .pre-commit-config.yaml (gitleaks runs only there, not in CI)
            shellHook = ''
              if [ -f .pre-commit-config.yaml ] && git rev-parse --git-dir >/dev/null 2>&1 \
                && [ ! -f "$(git rev-parse --git-path hooks/pre-push)" ]; then
                pre-commit install
              fi
            '';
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
