{
  config,
  lib,
  pkgs,
  ...
}: # On-demand local LanguageTool server (start with `lt`, auto-stops on logout)
let
  mkOnDemandService = import ../lib/on-demand.nix { inherit lib pkgs; };
in
lib.mkMerge [
  {
    services.languagetool = {
      enable = true;
      public = false; # Strictly bind to loopback
      # Avoid wildcard "*" CORS (which lets arbitrary websites query localhost:8081).
      # Firefox WebExtensions with host permissions bypass CORS; override in private config
      # to "moz-extension://<uuid>" if a specific browser extension requires it.
      allowOrigin = lib.mkDefault null;
    };

    systemd.services.languagetool.serviceConfig = {
      NoNewPrivileges = true;
      ProtectSystem = "strict";
      PrivateTmp = true;
      PrivateDevices = true;
      ProtectKernelTunables = true;
      ProtectKernelModules = true;
      ProtectKernelLogs = true;
      ProtectControlGroups = true;
      ProtectClock = true;
      ProtectHostname = true;
      RestrictNamespaces = lib.mkForce true; # Override upstream module's `[ "" ]` reset
      RestrictRealtime = true;
      RestrictSUIDSGID = true;
      LockPersonality = true;
      SystemCallArchitectures = "native";
      IPAddressDeny = "any";
      IPAddressAllow = "localhost";
      RestrictAddressFamilies = [
        "AF_INET"
        "AF_INET6"
        "AF_UNIX"
      ];
    };
  }
  (mkOnDemandService {
    name = "languagetool";
    cmdName = "lt";
    units = [ "languagetool.service" ];
    description = "Run LanguageTool server until logout";
    onDemand = !config.isServer;
  })
]
