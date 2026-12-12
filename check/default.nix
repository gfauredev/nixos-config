{ lib, pkgs }: # Declarative configuration audits: one flake check per semantic module in nixos/ and home/
{
  nixosConfigs, # NixOS configurations to audit (attrset name → nixosSystem)
  homeConfigs, # Home Manager configurations to audit (attrset name → homeManagerConfiguration)
}:
let
  # A module is a function of { lib, c, check, … } returning the list of failed invariants
  modulesIn =
    dir:
    lib.mapAttrs' (file: _: lib.nameValuePair (lib.removeSuffix ".nix" file) (dir + "/${file}")) (
      lib.filterAttrs (file: type: type == "regular" && lib.hasSuffix ".nix" file) (builtins.readDir dir)
    );
  checkFor =
    target: cond: msg:
    lib.optional (!cond) "${target}: ${msg}";
  nixosArgs = hostName: cfg: {
    inherit lib hostName;
    c = cfg.config;
    isLive = hostName == "live";
    check = checkFor hostName;
  };
  homeArgs = homeName: cfg: {
    inherit lib;
    c = cfg.config;
    check = checkFor homeName;
  };
  mkAudit =
    scope: configs: mkArgs: name: module:
    let
      failures = lib.concatLists (lib.mapAttrsToList (n: cfg: import module (mkArgs n cfg)) configs);
      checkName = "audit-${scope}-${name}";
    in
    lib.nameValuePair checkName (
      pkgs.runCommand "check-${checkName}" { } (
        if failures == [ ] then
          ''
            echo "${checkName}: all invariants hold (${toString (lib.length (lib.attrNames configs))} configurations)"
            touch $out
          ''
        else
          ''
            printf '%s failed:\n%s\n' ${checkName} ${
              lib.escapeShellArg (lib.concatStringsSep "\n" (map (f: "  - " + f) failures))
            } >&2
            exit 1
          ''
      )
    );
in
lib.mapAttrs' (mkAudit "nixos" nixosConfigs nixosArgs) (modulesIn ./nixos)
// lib.mapAttrs' (mkAudit "home" homeConfigs homeArgs) (modulesIn ./home)
