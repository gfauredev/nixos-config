{
  config,
  lib,
  ...
}: # Encrypted secrets provisioning via sops-nix (user passwords, Wi-Fi PSKs…), active when secrets.sopsFile is set
let
  imp = config.filesystem.impermanence;
  sopsEnabled = config.secrets.sopsFile != null;
  # Read the host age key directly from /persist (mounted in initrd via neededForBoot)
  # so sops-install-secrets-for-users can decrypt passwords before NixOS creates users.
  ageKeyPath = "${lib.optionalString imp.enable imp.persistPath}/var/lib/sops-nix/key.txt";
  userNames = builtins.attrNames config.user-def.users;

  # Wi-Fi PSKs: a `sops.secrets."wifi/<connection.id>"` declared by a private module becomes the system-owned PSK
  # of the ensureProfiles profile with that connection.id. sops-nix renders every PSK into one root-only env file
  # (tmpfs) and NetworkManager-ensure-profiles substitutes them into the profiles it writes to
  # /run/NetworkManager/system-connections (tmpfs, 0600). System-owned, so no secret agent is ever asked
  wifiIds = lib.optionals sopsEnabled (
    map (lib.removePrefix "wifi/") (
      lib.filter (lib.hasPrefix "wifi/") (lib.attrNames config.sops.secrets)
    )
  );
  # Env var per connection.id (hashed: any id is a valid, collision-free name)
  pskVar = id: "WIFI_PSK_${builtins.substring 0 16 (builtins.hashString "sha256" id)}";
  profileIds = lib.mapAttrsToList (
    _: profile: profile.connection.id
  ) config.networking.networkmanager.ensureProfiles.profiles;
  pskIds = lib.filter (id: lib.elem id profileIds) wifiIds;
  pskEnv = "nm-wifi-psk.env";
in
{
  # Extends nixpkgs' ensureProfiles profile submodule (type only, so both declarations merge): a profile reads
  # its own connection.id, which an outer definition of `profiles` couldn't without infinite recursion
  options.networking.networkmanager.ensureProfiles.profiles = lib.mkOption {
    type = lib.types.attrsOf (
      lib.types.submodule (
        { config, ... }:
        let
          hasPsk = lib.elem config.connection.id wifiIds;
        in
        {
          # mkIf on each key, not on the section: the section's name must be known without reading connection.id
          # (freeform settings and declared options form one attrset). Sections left empty are dropped by nixpkgs
          config.wifi-security = {
            key-mgmt = lib.mkIf hasPsk (lib.mkDefault "wpa-psk"); # Set "sae" for WPA3-only networks
            psk = lib.mkIf hasPsk ("$" + pskVar config.connection.id); # envsubst at ensure-profiles start
          };
        }
      )
    );
  };

  config = lib.mkIf sopsEnabled {
    sops = {
      defaultSopsFile = config.secrets.sopsFile;
      age = {
        keyFile = ageKeyPath;
        # Standalone host age key (laptops do not run OpenSSH / have no /etc/ssh host key)
        sshKeyPaths = [ ];
      };
      secrets = lib.listToAttrs (
        map (u: {
          name = "user-password/${u}";
          value = {
            neededForUsers = true;
          };
        }) userNames
      );
      templates = lib.mkIf (pskIds != [ ]) {
        ${pskEnv} = {
          # Single quotes keep each PSK verbatim in the systemd EnvironmentFile (a PSK can't contain one)
          content = lib.concatMapStrings (
            id: "${pskVar id}='${config.sops.placeholder."wifi/${id}"}'\n"
          ) pskIds;
          restartUnits = [ "NetworkManager-ensure-profiles.service" ];
        };
      };
    };

    networking.networkmanager.ensureProfiles.environmentFiles = lib.mkIf (pskIds != [ ]) [
      config.sops.templates.${pskEnv}.path
    ];

    warnings = map (
      id:
      "sops.secrets.\"wifi/${id}\" matches no networking.networkmanager.ensureProfiles.profiles.<name>.connection.id"
    ) (lib.subtractLists profileIds wifiIds);

    users.users = lib.genAttrs userNames (u: {
      hashedPasswordFile = config.sops.secrets."user-password/${u}".path;
    });
  };
}
