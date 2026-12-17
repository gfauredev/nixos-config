{
  config,
  lib,
  ...
}: # Encrypted secrets provisioning via sops-nix (user passwords, etc.), active when secrets.sopsFile is set
let
  imp = config.filesystem.impermanence;
  # Read the host age key directly from /persist (mounted in initrd via neededForBoot)
  # so sops-install-secrets-for-users can decrypt passwords before NixOS creates users.
  ageKeyPath = "${lib.optionalString imp.enable imp.persistPath}/var/lib/sops-nix/key.txt";
  userNames = builtins.attrNames config.user-def.users;
in
{
  config = lib.mkIf (config.secrets.sopsFile != null) {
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
    };

    users.users = lib.genAttrs userNames (u: {
      hashedPasswordFile = config.sops.secrets."user-password/${u}".path;
    });
  };
}
