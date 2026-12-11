{
  description = "Example Private Nix Configurations Flake";
  inputs = {
    public.url = "git+https://github.com/gfauredev/nixos-config"; # Most of config in this public Git repo
    sops-nix = {
      url = "github:Mic92/sops-nix"; # Encrypted secrets management
      inputs.nixpkgs.follows = "public/nixpkgs";
    };
  };
  outputs =
    {
      self,
      public,
      sops-nix,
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
              sops-nix.nixosModules.sops # Decrypt secrets from ./secret/secret.yaml
              ./system/sops.nix # Encrypted user passwords (hashedPasswordFile)
            ];
          }) hostNames
        ))
        // {
          # Acknowledged: embeds private `self` into the Live ISO (secrets in ./secret/ remain SOPS-encrypted,
          # and sops-nix is omitted from `live` so no host decryption keys are embedded); keep USB media secured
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
