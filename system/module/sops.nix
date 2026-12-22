{
  config,
  lib,
  options,
  pkgs,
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
  # declares `sops.secrets."<kind>/<connection.id>"` and injects it as a system-owned secret so NetworkManager
  # never prompts for it. NetworkManager-ensure-profiles reads it from its sops-nix file (tmpfs) and substitutes
  # it into the profile it writes to /run/NetworkManager/system-connections (tmpfs, 0600).
  nmSecretKinds = [
    "wifi" # WPA/WPA2/WPA3-Personal (wifi-security.psk, key-mgmt defaults to wpa-psk)
    "802-1x" # WPA-Enterprise (eduroam…) & wired 802.1X (802-1x.password, Wi-Fi key-mgmt defaults to wpa-eap)
  ];
  nmSecretType = lib.types.nullOr (lib.types.enum nmSecretKinds);
  # Hashed env var name so any connection.id gives a valid, collision-free identifier for envsubst
  nmSecretVar =
    name: "NM_${lib.toUpper (builtins.substring 0 16 (builtins.hashString "sha256" name))}";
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
  # Public CA bundle, used to verify 802.1X servers unless the profile sets its institution's own ca-cert
  publicCaBundle = "/etc/ssl/certs/ca-certificates.crt";
  profileMetas = options.networking.networkmanager.ensureProfiles.profiles.valueMeta.attrs or { };
  hasEnsureProfiles = config.networking.networkmanager.enable && profileMetas != { };
  # Deduplicated { name, var } entries for every ensureProfiles profile declaring `secret`
  nmSecrets = lib.optionals (sopsEnabled && config.networking.networkmanager.enable) (
    map
      (name: {
        inherit name;
        var = nmSecretVar name;
      })
      (
        lib.unique (
          lib.concatLists (
            lib.mapAttrsToList (
              _: subMeta:
              let
                kind = profileSecret subMeta.configuration.options;
              in
              lib.optional (kind != null) "${kind}/${subMeta.configuration.config.connection.id}"
            ) profileMetas
          )
        )
      )
  );
in
{
  # Extends nixpkgs' ensureProfiles profile submodule (type only, so declarations merge with nixpkgs & trusted-networks.nix)
  options.networking.networkmanager.ensureProfiles.profiles = lib.mkOption {
    type = lib.types.attrsOf (
      lib.types.submodule (
        {
          config,
          options,
          ...
        }:
        let
          kind = profileSecret options;
          hasSecret = sopsEnabled && kind != null;
          secretVar = nmSecretVar "${kind}/${config.connection.id}";
          isWifi = lib.elem (config.connection.type or "") [
            "wifi"
            "802-11-wireless"
          ];
          keyMgmt =
            if hasSecret && kind == "wifi" then
              "wpa-psk"
            else if hasSecret && kind == "802-1x" && isWifi then
              "wpa-eap"
            else
              "";
        in
        {
          options.secret = lib.mkOption {
            type = nmSecretType;
            default = null;
            apply = _: { };
            description = "SOPS secret kind for this profile (\"wifi\" or \"802-1x\"); declares sops.secrets.\"<kind>/<connection.id>\"";
          };
          # mkIf on each key, not on sections: section names must be known without reading config/options
          # (freeform settings and declared options form one attrset). Sections left empty are dropped by nixpkgs
          config = {
            wifi.mode = lib.mkIf isWifi (lib.mkDefault "infrastructure");
            wifi-security = {
              key-mgmt = lib.mkIf (keyMgmt != "") (lib.mkDefault keyMgmt); # E.g. set "sae" for WPA3-only
              psk = lib.mkIf (hasSecret && kind == "wifi") ("$" + secretVar); # envsubst at ensure-profiles start
              psk-flags = lib.mkIf (hasSecret && kind == "wifi") (lib.mkDefault 0); # System-owned secret
            };
            "802-1x" = {
              password = lib.mkIf (hasSecret && kind == "802-1x") ("$" + secretVar);
              password-flags = lib.mkIf (hasSecret && kind == "802-1x") (lib.mkDefault 0);
              # Without any CA, wpa_supplicant accepts every certificate (domain-suffix-match included, matched on a
              # self-signed one): a rogue access point with the same SSID would collect the password
              ca-cert = lib.mkIf (hasSecret && kind == "802-1x") (lib.mkDefault publicCaBundle);
            };
          };
        }
      )
    );
  };

  config = lib.mkMerge [
    # Anyone can get a certificate from a public CA: the server name must be checked too
    (lib.mkIf hasEnsureProfiles {
      warnings = lib.concatLists (
        lib.mapAttrsToList (
          name: profile:
          let
            auth = profile."802-1x" or { };
          in
          lib.optional
            (
              (auth.ca-cert or null) == publicCaBundle
              && !(auth ? domain-suffix-match || auth ? domain-match || auth ? altsubject-matches)
            )
            "NetworkManager profile ${name} trusts any public certificate as its 802.1X server: set 802-1x.domain-suffix-match, or 802-1x.ca-cert to your institution's CA"
        ) config.networking.networkmanager.ensureProfiles.profiles
      );
    })
    # nixpkgs sets UMask = "0177" and runs `mkdir -p`, creating the directory 0600 (missing +x): ensure 0700 first
    (lib.mkIf hasEnsureProfiles {
      systemd.services.NetworkManager-ensure-profiles.script = lib.mkBefore ''
        ${pkgs.coreutils}/bin/install -d -m 0700 /run/NetworkManager/system-connections
      '';
    })
    (lib.mkIf sopsEnabled {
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
          ++ map (s: {
            inherit (s) name;
            value = {
              # Restart NetworkManager-ensure-profiles (rewriting the profiles) when a secret changes
              restartUnits = [ "NetworkManager-ensure-profiles.service" ];
            };
          }) nmSecrets
        );
      };

      # Each secret is read verbatim from its file (any character, no env file quoting) and escaped for the
      # keyfile format, which unescapes \\ \s \t \n \r and drops a value's leading whitespace
      systemd.services.NetworkManager-ensure-profiles.script = lib.mkIf (nmSecrets != [ ]) (
        lib.mkBefore (
          ''
            nm_keyfile_value() {
              if [ ! -r "$1" ]; then
                printf 'NetworkManager-ensure-profiles: unreadable secret %s\n' "$1" >&2
                return 1
              fi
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
          ) nmSecrets
        )
      );

      users.users = lib.genAttrs userNames (u: {
        hashedPasswordFile = config.sops.secrets."user-password/${u}".path;
      });
    })
  ];
}
