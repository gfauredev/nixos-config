{
  lib,
  options,
  ...
}: # Extend NetworkManager ensureProfiles with a per-profile `trusted` flag feeding trusted-networks.uuids
let
  # Deterministic RFC 4122 UUIDv5-shaped identifier from a profile name when connection.uuid is omitted
  profileUuid =
    name:
    let
      h = builtins.hashString "sha256" "nixos-config:nm-profile:${name}";
    in
    lib.concatStringsSep "-" [
      (builtins.substring 0 8 h)
      (builtins.substring 8 4 h)
      "5${builtins.substring 13 3 h}"
      "8${builtins.substring 17 3 h}"
      (builtins.substring 20 12 h)
    ];

  # Resolve the raw boolean `trusted` option before `apply = _: { }` strips it from the profile attrset
  # (nixpkgs' ensureProfiles.profiles applies `filterAttrsRecursive (_: v: v != { })`, so empty `{ }`
  # is dropped before `pkgs.formats.ini` generates the `.nmconnection` keyfile).
  profileTrusted =
    subOpts:
    let
      defs = subOpts.trusted.definitionsWithLocations;
    in
    builtins.seq subOpts.trusted.value (
      if defs == [ ] then false else lib.types.bool.merge [ "trusted" ] defs
    );

  trustedProfileUuids = lib.concatLists (
    lib.mapAttrsToList (
      _: subMeta:
      let
        subCfg = subMeta.configuration.config;
        subOpts = subMeta.configuration.options;
      in
      lib.optional (profileTrusted subOpts) subCfg.connection.uuid
    ) (options.networking.networkmanager.ensureProfiles.profiles.valueMeta.attrs or { })
  );
in
{
  # Extends nixpkgs' ensureProfiles profile submodule (type only, so declarations merge with nixpkgs & sops.nix)
  options.networking.networkmanager.ensureProfiles.profiles = lib.mkOption {
    type = lib.types.attrsOf (
      lib.types.submodule (
        {
          name,
          config,
          options,
          ...
        }:
        let
          isTrusted = profileTrusted options;
          isLan = lib.elem (config.connection.type or "") [
            "wifi"
            "802-11-wireless"
            "ethernet"
            "802-3-ethernet"
          ];
        in
        {
          options.trusted = lib.mkOption {
            type = lib.types.bool;
            default = false;
            apply = _: { };
            description = "Trust this NetworkManager profile for LAN sharing (adds its connection.uuid to trusted-networks.uuids)";
          };
          # mkIf on each key, not on sections: section names must be known without reading config/options
          # (freeform settings and declared options form one attrset). Sections left empty are dropped by nixpkgs
          config = {
            connection.uuid = lib.mkIf isTrusted (lib.mkDefault (profileUuid name));
            # NetworkManager only auto-fills method=auto when [ipv4]/[ipv6] is absent; emitting
            # dhcp-send-hostname creates those sections, so method must be present too
            ipv4 = {
              method = lib.mkIf (isTrusted && isLan) (lib.mkDefault "auto");
              dhcp-send-hostname = lib.mkIf (isTrusted && isLan) (lib.mkDefault true);
            };
            ipv6 = {
              method = lib.mkIf (isTrusted && isLan) (lib.mkDefault "auto");
              dhcp-send-hostname = lib.mkIf (isTrusted && isLan) (lib.mkDefault true);
            };
          };
        }
      )
    );
  };

  config.trusted-networks.uuids = trustedProfileUuids;
}
