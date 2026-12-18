{
  config,
  lib,
  pkgs,
  pkgs-unstable,
  ...
}: # On-demand local Actual Budget + Caddy HTTPS proxy (start with `finance`, auto-stops on logout)
let
  inherit (import ../../lib { inherit lib; }) readScript;
  mkOnDemandService = import ../lib/on-demand.nix { inherit lib pkgs; };
  caDir = "/var/lib/caddy/local-ca";
  caCert = "${caDir}/root.crt";
  caKey = "${caDir}/root.key";
in
lib.mkMerge [
  {
    services = {
      actual = {
        enable = true; # Finances software (needs HTTPS for Bank Sync)
        package = pkgs-unstable.actual-server; # Latest bank sync wanted
        settings = {
          hostname = "127.0.0.1";
          port = 3000;
        };
      };
      caddy = {
        enable = true; # Local HTTPS reverse proxy (Bank Sync)
        enableReload = false; # Fully restart instead, reload needs admin API
        globalConfig = ''
          admin off
          default_bind 127.0.0.1 ::1
          skip_install_trust
          pki {
            ca local {
              root {
                cert ${caCert}
                key ${caKey}
              }
            }
          }
        '';
        virtualHosts."actual.localhost".extraConfig = ''
          bind 127.0.0.1 ::1
          tls internal
          reverse_proxy 127.0.0.1:${toString config.services.actual.settings.port}
        '';
      };
    };

    systemd.services = {
      # Generate a Name-Constrained root CA restricted strictly to localhost / *.localhost
      caddy-init-local-ca = {
        description = "Generate Name-Constrained localhost root CA for Caddy";
        before = [ "caddy.service" ];
        requiredBy = [ "caddy.service" ];
        unitConfig.ConditionPathExists = "!${caCert}";
        serviceConfig = {
          Type = "oneshot";
          User = config.services.caddy.user;
          Group = config.services.caddy.group;
          StateDirectory = "caddy";
          StateDirectoryMode = "0700";
          UMask = "0077";
          ExecStart = lib.getExe (
            pkgs.writeShellApplication {
              name = "caddy-init-local-ca";
              runtimeInputs = [
                pkgs.coreutils
                pkgs.openssl
              ];
              runtimeEnv = {
                CA_DIR = caDir;
                CA_CERT = caCert;
                CA_KEY = caKey;
              };
              text = readScript ./script/caddy-init-local-ca.sh;
            }
          );
        };
      };

      actual.serviceConfig = {
        NoNewPrivileges = true;
        RestrictNamespaces = true;
        RestrictRealtime = true;
        RestrictSUIDSGID = true;
        SystemCallArchitectures = "native";
      };

      caddy.serviceConfig = {
        NoNewPrivileges = true;
        ProtectSystem = "strict";
        ProtectHome = true;
        PrivateTmp = true;
        PrivateDevices = true;
        ProtectKernelTunables = true;
        ProtectKernelModules = true;
        ProtectKernelLogs = true;
        ProtectControlGroups = true;
        ProtectClock = true;
        ProtectHostname = true;
        RestrictNamespaces = true;
        RestrictRealtime = true;
        RestrictSUIDSGID = true;
        LockPersonality = true;
        CapabilityBoundingSet = "CAP_NET_BIND_SERVICE";
        SystemCallArchitectures = "native";
        StateDirectoryMode = "0700";
        IPAddressDeny = "any";
        IPAddressAllow = "localhost";
        RestrictAddressFamilies = [
          "AF_INET"
          "AF_INET6"
          "AF_UNIX"
        ];
      };
    };

    # Remind to trust Caddy's Name-Constrained local root CA in private config
    system.activationScripts.caddy-ca-hint.text = ''
      if [ -f "${caCert}" ] && ! ${pkgs.openssl}/bin/openssl verify -CAfile /etc/ssl/certs/ca-bundle.crt "${caCert}" >/dev/null 2>&1; then
        printf '\nINFO: Caddy Name-Constrained localhost CA is not yet trusted system-wide (needed for https://actual.localhost).\n' >&2
        printf '  Add its root.crt to security.pki.certificates in system config flake:\n' >&2
        printf '  sudo cat %s\n\n' "${caCert}" >&2
      fi
    '';
  }
  (mkOnDemandService {
    name = "finance";
    units = [
      "actual.service"
      "caddy.service"
    ];
    description = "Run Actual Budget and Caddy reverse proxy until logout";
    onDemand = !config.isServer;
  })
]
