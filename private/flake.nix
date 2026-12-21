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
    in
    {
      nixosConfigurations =
        public.nixosConfigurations
        // (builtins.listToAttrs (
          map (hostName: {
            name = hostName;
            value = extendSystem hostName [
              { secrets.sopsFile = ./secret/secret.yaml; } # Encrypted user passwords & secrets (public system/module/sops.nix)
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
          map (u: {
            name = "${u.name}@${hostName}";
            value = (public.lib.mkHomeForHost hostName u).extendModules {
              modules = [
                ./home
                { user = u; }
                # Encrypted user secrets (public home/module/sops.nix); keep SSH keys in a user-only file (e.g. ./secret/user.yaml)
                { secrets.sopsFile = ./secret/secret.yaml; }
              ];
            };
          }) (builtins.attrValues user-def.users-extended)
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
