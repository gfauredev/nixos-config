{
  description = "Example Private Nix Configurations Flake";
  inputs = {
    public.url = "git+https://github.com/gfauredev/nixos-config"; # Most of config in this public Git repo (brings sops-nix)
  };
  outputs =
    {
      self,
      public,
    }:
    let
      user-def = import ./user.nix; # Common users configurations
      hostNames = builtins.attrNames (removeAttrs public.nixosConfigurations [ "live" ]);
      extendSystem =
        hostName: extraModules:
        public.lib.mkSystemForHost hostName {
          inherit user-def;
          extraModules = [ ./system ] ++ extraModules;
        };
      opt = cond: x: if cond then [ x ] else [ ];
    in
    {
      nixosConfigurations =
        public.nixosConfigurations
        // (builtins.listToAttrs (
          map (hostName: {
            name = hostName;
            value = extendSystem hostName [
              { secrets.sopsFile = ./secret/secret.yaml; } # Encrypted user passwords & host secrets (public system/module/sops.nix)
            ];
          }) hostNames
        ))
        // {
          # WARN Embeds private `self` into the Live ISO (secrets remain SOPS-encrypted,
          # `live` sets no secrets.sopsFile so no host decryption keys are embedded); keep USB media secured
          live = extendSystem "live" [
            { environment.etc.nix-flake.source = self; } # Include this repo
          ];
        };
      packages.x86_64-linux.default = self.nixosConfigurations.live.config.system.build.isoImage;
      homeConfigurations = builtins.listToAttrs (
        builtins.concatMap (
          hostName:
          map (
            u:
            let
              userModule = ./home + "/${u.name}.nix";
              userSops = ./secret/user + "/${u.name}.yaml";
            in
            {
              name = "${u.name}@${hostName}";
              value = (public.lib.mkHomeForHost hostName u).extendModules {
                # Per-user config (./home/<user>.nix) & SOPS file (./secret/user/<user>.yaml, encrypted only
                # to that user's ~/.config/sops/age/keys.txt — never host or other users' keys)
                modules = [
                  ./home
                  { user = u; }
                ]
                ++ opt (builtins.pathExists userModule) userModule
                ++ opt (builtins.pathExists userSops) { secrets.sopsFile = userSops; };
              };
            }
          ) (builtins.attrValues user-def.users-extended)
        ) hostNames
      );
      # Evaluate all private nixosConfigurations/homeConfigurations and lint/scan private files
      checks = public.lib.mkChecks {
        root = ./.;
        inherit (self) nixosConfigurations homeConfigurations;
        prunePaths = [ "public" ];
      };
      inherit (public) devShells formatter;
    };
}
