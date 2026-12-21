{
  config,
  lib,
  pkgs,
  ...
}: # Automatically clone or fast-forward configured Nix flake repositories during Home Manager activation
let
  inherit (import ../../lib { inherit lib; }) readScript;
  loc = config.location;

  pullConfigRepo = pkgs.writeShellApplication {
    name = "pull-config-repo";
    runtimeInputs = [
      pkgs.coreutils
      config.programs.git.package
      pkgs.openssh
    ];
    text = readScript ./script/pull-config-repo.sh;
  };

  repos =
    lib.optional (loc.remote.public != null) {
      dir = loc.public;
      url = loc.remote.public;
    }
    ++ lib.optional (loc.remote.private != null) {
      dir = loc.private;
      url = loc.remote.private;
    };
  after = [ "linkGeneration" ] ++ lib.optional (config.secrets.sopsFile != null) "sops-nix";
  commands = lib.concatMapStringsSep "\n" (
    r: "run ${lib.getExe pullConfigRepo} ${lib.escapeShellArg r.dir} ${lib.escapeShellArg r.url}"
  ) repos;
in
{
  # Runs after linkGeneration (~/.config/git/config, ~/.ssh/config) and after sops-nix (provisioned SSH keys)
  home.activation.pullConfigFlakes = lib.mkIf (repos != [ ]) (lib.hm.dag.entryAfter after commands);
}
