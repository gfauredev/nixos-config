{
  config,
  lib,
  pkgs,
  pkgs-unstable,
  ...
}: # On-demand local Actual Budget + Caddy HTTPS proxy (start with `finance`, auto-stops on logout)
let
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
              text = ''
                mkdir -p "${caDir}"
                chmod 0700 "${caDir}"
                tmp_key=$(mktemp "${caDir}/root.key.XXXXXX")
                tmp_crt=$(mktemp "${caDir}/root.crt.XXXXXX")
                trap 'rm -f "$tmp_key" "$tmp_crt"' EXIT
                openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 -nodes \
                  -keyout "$tmp_key" -out "$tmp_crt" -days 3650 \
                  -subj "/CN=Caddy Localhost Root CA" \
                  -addext "basicConstraints=critical,CA:TRUE,pathlen:1" \
                  -addext "keyUsage=critical,keyCertSign,cRLSign" \
                  -addext "nameConstraints=critical,permitted;DNS:localhost,permitted;DNS:.localhost"
                chmod 0600 "$tmp_key"
                chmod 0644 "$tmp_crt"
                mv -f "$tmp_key" "${caKey}"
                mv -f "$tmp_crt" "${caCert}"
                # Clear any legacy Caddy-generated intermediate certs so Caddy re-issues under the new root CA
                rm -rf /var/lib/caddy/.local/share/caddy/pki/authorities/local
                trap - EXIT
              '';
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
