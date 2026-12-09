{
  description = "Example Private NixOS Configurations";
  inputs = {
    self.submodules = true; # Force usage of git submodules sub flakes
    public.url = ./public; # Most of the config in this public Git repository
    # sops.url = "github:Mic92/sops-nix"; # Encrypted secrets management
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
            value = extendSystem hostName [ ];
          }) hostNames
        ))
        // {
          # Acknowledged: embeds private `self` (including private/user.nix & ./system) unencrypted into the Live ISO; keep built ISO / USB media physically secured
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
