{
  config,
  lib,
  options,
  ...
}: # Encrypted secrets provisioning via sops-nix (user passwords, network secrets…), active when secrets.sopsFile is set
let
  imp = config.filesystem.impermanence;
  sopsEnabled = config.secrets.sopsFile != null;
  # Read the host age key directly from /persist (mounted in initrd via neededForBoot)
  # so sops-install-secrets-for-users can decrypt passwords before NixOS creates users.
  ageKeyPath = "${lib.optionalString imp.enable imp.persistPath}/var/lib/sops-nix/key.txt";
  userNames = builtins.attrNames config.user-def.users;

  # NetworkManager secrets: setting `secret = "wifi"` or `secret = "802-1x"` on an ensureProfiles profile
  # auto-declares `sops.secrets."<kind>/<connection.id>"` (manual `sops.secrets` declarations still work too)
  # and injects it as a system-owned secret so NetworkManager never prompts for it.
  # NetworkManager-ensure-profiles reads it from its sops-nix file (tmpfs) and substitutes it into the profile
  # it writes to /run/NetworkManager/system-connections (tmpfs, 0600).
  nmSecretKinds = {
    wifi = {
      section = "wifi-security";
      key = "psk"; # WPA/WPA2/WPA3-Personal
      key-mgmt = "wpa-psk";
    };
    "802-1x" = {
      section = "802-1x";
      key = "password"; # WPA-Enterprise (eduroam…) & wired 802.1X, with the profile's own eap & identity
      key-mgmt = "wpa-eap";
    };
  };
  nmSecretType = lib.types.nullOr (lib.types.enum (lib.attrNames nmSecretKinds));
  # Resolve the raw `secret` option before `apply = _: { }` strips it from the profile attrset
  # (nixpkgs' ensureProfiles.profiles applies `filterAttrsRecursive (_: v: v != { })`, removing empty `{ }`
  # so `secret` never reaches `pkgs.formats.ini` / NetworkManager's `.nmconnection` keyfile).
  profileSecret =
    subOpts:
    let
      defs = subOpts.secret.definitionsWithLocations;
    in
    builtins.seq subOpts.secret.value (
      if defs == [ ] then null else nmSecretType.merge [ "secret" ] defs
    );
  profileMetas = options.networking.networkmanager.ensureProfiles.profiles.valueMeta.attrs or { };
  profileIds = lib.mapAttrsToList (
    _: subMeta: subMeta.configuration.config.connection.id
  ) profileMetas;
  profileSecretNames = lib.unique (
    lib.concatLists (
      lib.mapAttrsToList (
        _: subMeta:
        let
          kind = profileSecret subMeta.configuration.options;
        in
        lib.optional (kind != null) "${kind}/${subMeta.configuration.config.connection.id}"
      ) profileMetas
    )
  );
  # { kind, id, name, var } for each NetworkManager secret declared (whether a profile matches it or not)
  nmSecrets = lib.optionals sopsEnabled (
    lib.concatMap (
      name:
      let
        parts = lib.splitString "/" name;
        kind = lib.head parts;
        id = lib.concatStringsSep "/" (lib.tail parts);
      in
      lib.optional (nmSecretKinds ? ${kind} && lib.length parts > 1) {
        inherit kind id name;
        # Hashed: any connection.id gives a valid, collision-free variable name
        var = "NM_${lib.toUpper (builtins.substring 0 16 (builtins.hashString "sha256" name))}";
      }
    ) (lib.attrNames config.sops.secrets)
  );
  nmSecretFor = kind: id: lib.findFirst (s: s.kind == kind && s.id == id) null nmSecrets;
  usedNmSecrets = lib.filter (s: lib.elem s.id profileIds) nmSecrets;
in
{
  # Extends nixpkgs' ensureProfiles profile submodule (type only, so both declarations merge): a profile reads
  # its own connection.id, which an outer definition of `profiles` couldn't without infinite recursion
  options.networking.networkmanager.ensureProfiles.profiles = lib.mkOption {
    type = lib.types.attrsOf (
      lib.types.submodule (
        { config, ... }:
        let
          inherit (config.connection) id;
          psk = nmSecretFor "wifi" id;
          eap = nmSecretFor "802-1x" id;
          isWifi = lib.elem config.connection.type [
            "wifi"
            "802-11-wireless"
          ];
          keyMgmt =
            if psk != null then
              nmSecretKinds.wifi.key-mgmt
            else
              lib.optionalString (eap != null && isWifi) nmSecretKinds."802-1x".key-mgmt;
        in
        {
          options.secret = lib.mkOption {
            type = nmSecretType;
            default = null;
            apply = _: { };
            description = "SOPS secret kind for this profile (\"wifi\" or \"802-1x\"); auto-declares sops.secrets.\"<kind>/<connection.id>\"";
          };
          # mkIf on each key, not on sections: section names must be known without reading connection.id
          # (freeform settings and declared options form one attrset). Sections left empty are dropped by nixpkgs
          config = {
            wifi-security = {
              key-mgmt = lib.mkIf (keyMgmt != "") (lib.mkDefault keyMgmt); # E.g. set "sae" for WPA3-only
              psk = lib.mkIf (psk != null) ("$" + psk.var); # envsubst at ensure-profiles start
            };
            "802-1x".password = lib.mkIf (eap != null) ("$" + eap.var);
          };
        }
      )
    );
  };

  # Restart NetworkManager-ensure-profiles (rewriting the profiles) when one of their secrets changes
  options.sops.secrets = lib.mkOption {
    type = lib.types.attrsOf (
      lib.types.submodule (
        { name, ... }:
        {
          config.restartUnits = lib.mkIf (lib.any (s: s.name == name) usedNmSecrets) [
            "NetworkManager-ensure-profiles.service"
          ];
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
        ++ map (name: {
          inherit name;
          value = { };
        }) profileSecretNames
      );
    };

    # Each secret is read verbatim from its file (any character, no env file quoting) and escaped for the
    # keyfile format, which unescapes \\ \s \t \n \r and drops a value's leading whitespace
    systemd.services.NetworkManager-ensure-profiles.script = lib.mkIf (usedNmSecrets != [ ]) (
      lib.mkBefore (
        ''
          nm_keyfile_value() {
            local v
            v=$(<"$1")
            v=''${v//\\/\\\\}
            case $v in
              " "*) v="\\s''${v:1}" ;;
              $'\t'*) v="\\t''${v:1}" ;;
            esac
            printf '%s' "$v"
          }
        ''
        + lib.concatMapStrings (
          s:
          "export ${s.var}=\"$(nm_keyfile_value ${lib.escapeShellArg config.sops.secrets.${s.name}.path})\"\n"
        ) usedNmSecrets
      )
    );

    warnings = map (
      s:
      "sops.secrets.\"${s.name}\" matches no networking.networkmanager.ensureProfiles.profiles.<name>.connection.id"
    ) (lib.filter (s: !lib.elem s.id profileIds) nmSecrets);

    users.users = lib.genAttrs userNames (u: {
      hashedPasswordFile = config.sops.secrets."user-password/${u}".path;
    });
  };
}
