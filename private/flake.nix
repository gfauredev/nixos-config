{
  description = "Example Private NixOS Configurations";
  inputs = {
    self.submodules = true; # Force usage of git submodules sub flakes
    public.url = ./public; # Most of the config in this public Git repository
    sops.url = "github:Mic92/sops-nix"; # Encrypted secrets management
  };
  outputs =
    {
      self,
      public,
      sops,
    }:
    let
      user-def = import ./user.nix; # Common users configurations
    in
    {
      nixosConfigurations = public.nixosConfigurations // {
        griffin = public.nixosConfigurations.griffin.extendModules {
          modules = [
            ./system
            { inherit user-def; }
          ];
        };
        live = public.nixosConfigurations.live.extendModules {
          modules = [
            ./system
            { inherit user-def; }
            { environment.etc.config-flake.source = self; } # Include this repo
          ];
        };
      };
      packages.x86_64-linux.default = self.nixosConfigurations.live.config.system.build.isoImage;
      homeConfigurations =
        public.homeConfigurations
        // (builtins.listToAttrs (
          map (
            u:
            let
              key = "${u.name}@griffin";
            in
            {
              name = key;
              value = (public.homeConfigurations.${key} or public.homeConfigurations."gf@griffin").extendModules {
                modules = [
                  ./home
                  { user = u; }
                ];
              };
            }
          ) (builtins.attrValues user-def.users-extended)
        ));
      devShells = public.devShells;
    };
}
