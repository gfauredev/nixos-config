{
  description = "Example Private NixOS Configurations";
  inputs = {
    self.submodules = true; # Force usage of git submodules sub flakes
    public.url = ./public; # Most of the config in this public Git repository
    # sops-nix.url = "github:Mic92/sops-nix"; # Encrypted secrets management
    # agenix.url = "github:ryantm/agenix"; # Encrypted secrets management
  };
  outputs =
    { self, public }:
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
      # TODO Generalized for every user defined in user-def
      homeConfigurations = public.homeConfigurations // {
        "${user-def.users.gf.name}@griffin" =
          public.homeConfigurations."${user-def.users.gf.name}@griffin".extendModules
            {
              modules = [
                ./home
                { user = user-def.users-extended.gf; }
              ];
            };
      };
    };
}
