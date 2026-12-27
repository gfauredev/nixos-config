{
  config,
  lib,
  ...
}: # What the live ISO installer (system/script/live-install.sh) & nix-cache-export need to know before wiping a disk
let
  fs = config.filesystem;
  # sops-nix secret provisioning a user's hashedPasswordFile, if any
  sopsSecretFor =
    path:
    lib.findFirst (s: s.path == path) null (
      lib.attrValues (lib.filterAttrs (_: s: s.neededForUsers or false) (config.sops.secrets or { }))
    );
  usable = h: h != null && h != "" && !(lib.hasPrefix "!" h) && !(lib.hasPrefix "*" h);
  loginUsers = lib.filterAttrs (name: u: name == "root" || u.isNormalUser) config.users.users;
in
{
  # JSON-serialisable (nix eval --json …config.system.build.installFacts)
  system.build.installFacts = {
    disko = fs.disko.enable;
    device = config.disko.devices.disk.main.device or null;
    luksDevice = config.boot.initrd.luks.devices.cryptroot.device or null;
    persist = if fs.impermanence.enable then fs.impermanence.persistPath else null;
    ageKey = config.sops.age.keyFile or null;
    # How each account can log in once installed, without anything the installer could not provide:
    # password: a hash in the configuration (or an empty one: no password); sops: a hash decrypted at boot by
    # sops-nix with the host age key; ssh: authorized keys with OpenSSH enabled
    logins = lib.mapAttrs (
      _: u:
      let
        secret = if u.hashedPasswordFile != null then sopsSecretFor u.hashedPasswordFile else null;
      in
      {
        password = lib.any usable [
          u.hashedPassword
          u.initialHashedPassword
          u.password
          u.initialPassword
        ];
        passwordFile = u.hashedPasswordFile;
        sops =
          if secret == null then
            null
          else
            {
              file = toString secret.sopsFile;
              inherit (secret) format key;
              # sops --extract path of the secret's (nested, "/"-separated) key in YAML/JSON files
              extract = lib.concatMapStrings (k: ''["${k}"]'') (lib.splitString "/" secret.key);
            };
        ssh =
          config.services.openssh.enable
          && (u.openssh.authorizedKeys.keys != [ ] || u.openssh.authorizedKeys.keyFiles != [ ]);
      }
    ) loginUsers;
  };
}
