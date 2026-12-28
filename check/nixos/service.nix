{
  lib,
  c,
  check,
  isLive,
  ...
}: # Local services: loopback-only exposure, sandboxing and fail-closed VPN killswitch binding
let
  qbtSvc = c.systemd.services.qbittorrent.serviceConfig;
  autobrr = c.systemd.services.autobrr.serviceConfig;
in
lib.optionals (!isLive) (
  # On-demand sessions (system/lib/on-demand.nix)
  check (
    let
      sessions = lib.filterAttrs (n: _: lib.hasSuffix "-session" n) c.systemd.user.services;
      cmds = lib.concatMap (
        s: lib.toList (s.serviceConfig.ExecStart or [ ]) ++ lib.toList (s.serviceConfig.ExecStop or [ ])
      ) (lib.attrValues sessions);
    in
    lib.all (cmd: builtins.match ".*/systemctl (start|stop) .* .*" cmd == null) cmds
  ) "On-demand sessions must run one systemctl per unit (systemd denies batched jobs to users)"
  ++ lib.optionals c.isServer (
    check
      (
        (c.boot.kernel.sysctl."kernel.panic" or 0) > 0
        && (c.systemd.settings.Manager.RuntimeWatchdogSec or null) != null
      )
      "servers must reboot by themselves after a kernel panic (kernel.panic) or a freeze (RuntimeWatchdogSec)"
  )
  ++ lib.optionals c.services.qbittorrent.enable (
    check (
      (c.services.qbittorrent.serverConfig.Preferences.WebUI.Address or "") == "127.0.0.1"
    ) "qBittorrent WebUI must bind strictly to 127.0.0.1"
    ++ check (
      (c.services.qbittorrent.serverConfig.Preferences.WebUI.LocalHostAuth or false) == true
    ) "qBittorrent WebUI LocalHostAuth must be enabled"
    ++ check (builtins.elem "nftables.service" (
      c.systemd.services.qbittorrent.bindsTo or [ ]
    )) "qBittorrent must bind fail-closed to nftables.service"
    ++ check (
      !(builtins.elem "AF_UNIX" (qbtSvc.RestrictAddressFamilies or [ "AF_UNIX" ]))
      && builtins.elem "-/run/nscd" (qbtSvc.InaccessiblePaths or [ ])
    ) "qBittorrent must block AF_UNIX and /run/nscd so host resolvers cannot leak DNS outside the VPN"
    ++ check (
      let
        session = c.services.qbittorrent.serverConfig.BitTorrent.Session or { };
        inProfile = path: lib.hasPrefix "${c.services.qbittorrent.profileDir}/" path;
      in
      lib.all (key: !(session ? ${key}) || inProfile session.${key}) [
        "DefaultSavePath"
        "TempPath"
        "TorrentExportDirectory"
        "FinishedTorrentExportDirectory"
      ]
    ) "qBittorrent save paths must stay under profileDir, its only writable path (ProtectSystem=strict)"
    ++ lib.optionals (c.torrent.interface != null) (
      check (
        (c.services.qbittorrent.serverConfig.BitTorrent.Session.Interface or "") == c.torrent.interface
      ) "qBittorrent must bind BitTorrent.Session.Interface to torrent.interface"
      ++ check (
        let
          qbt = c.services.qbittorrent.user;
          # Accept rules for qBittorrent leaving through a non-loopback interface
          qbtOut = builtins.filter (
            l:
            lib.hasInfix "accept" l
            && !(lib.hasInfix ''oifname "lo"'' l)
            && (lib.hasInfix ''skuid "${qbt}"'' l || lib.hasInfix ''{ "${qbt}",'' l)
          ) (lib.splitString "\n" (c.networking.nftables.tables.torrent-killswitch.content or ""));
        in
        map lib.trim qbtOut == [ ''meta skuid "${qbt}" oifname "${c.torrent.interface}" accept'' ]
      ) "torrent-killswitch must only let qBittorrent out through torrent.interface"
    )
  )
  ++ lib.optionals c.services.autobrr.enable (
    check ((autobrr.StateDirectoryMode or "") == "0700") "Autobrr must set StateDirectoryMode = 0700"
    ++ check (builtins.elem "nftables.service" (
      c.systemd.services.autobrr.bindsTo or [ ]
    )) "Autobrr must bind fail-closed to nftables.service"
    ++ check (builtins.elem "GODEBUG=netdns=go" (
      lib.toList (autobrr.Environment or [ ])
    )) "Autobrr must force Go's resolver (GODEBUG=netdns=go) so DNS follows its VPN resolv.conf"
    ++
      check (!(builtins.elem "AF_UNIX" (autobrr.RestrictAddressFamilies or [ "AF_UNIX" ])))
        "Autobrr must be denied AF_UNIX so host resolvers (nscd, resolved) cannot leak DNS outside the VPN"
  )
  ++ lib.optionals c.services.languagetool.enable (
    let
      ltCfg = c.systemd.services.languagetool.serviceConfig;
    in
    check (!c.services.languagetool.public) "LanguageTool must not be public"
    ++ check (
      (c.services.languagetool.allowOrigin or null) != "*"
    ) "LanguageTool must not allow wildcard CORS (*)"
    ++ check ((ltCfg.IPAddressDeny or "") == "any") "LanguageTool must set IPAddressDeny = any"
    ++ check ((ltCfg.NoNewPrivileges or false) == true) "LanguageTool must set NoNewPrivileges = true"
    ++ check ((ltCfg.ProtectSystem or false) == "strict") "LanguageTool must set ProtectSystem = strict"
    ++ check (
      (ltCfg.RestrictNamespaces or false) == true
    ) "LanguageTool must enforce RestrictNamespaces = true"
    ++ lib.optionals (!c.isServer) (
      check (
        (c.systemd.services.languagetool.wantedBy or [ ]) == [ ]
      ) "LanguageTool must stay on-demand (not started at boot) on PCs"
    )
  )
  ++ lib.optionals c.services.caddy.enable (
    let
      caddyCfg = c.systemd.services.caddy.serviceConfig;
    in
    check ((caddyCfg.IPAddressDeny or "") == "any") "Caddy local proxy must set IPAddressDeny = any"
    ++ check ((caddyCfg.NoNewPrivileges or false) == true) "Caddy must set NoNewPrivileges = true"
    ++ check ((caddyCfg.ProtectSystem or false) == "strict") "Caddy must set ProtectSystem = strict"
    ++ check ((caddyCfg.StateDirectoryMode or "") == "0700") "Caddy must set StateDirectoryMode = 0700"
    ++ lib.optionals (!c.isServer) (
      check (
        (c.systemd.services.caddy.wantedBy or [ ]) == [ ]
      ) "Caddy must stay on-demand (not started at boot) on PCs"
    )
  )
  ++ lib.optionals (c.services.actual.enable or false) (
    let
      actualCfg = c.systemd.services.actual.serviceConfig;
    in
    check (
      (c.services.actual.settings.hostname or "") == "127.0.0.1"
    ) "Actual Budget must bind strictly to 127.0.0.1"
    ++ check (
      (actualCfg.NoNewPrivileges or false) == true
    ) "Actual Budget must set NoNewPrivileges = true"
    ++ check (
      (actualCfg.RestrictNamespaces or false) == true
    ) "Actual Budget must set RestrictNamespaces = true"
    ++ lib.optionals (!c.isServer) (
      check (
        (c.systemd.services.actual.wantedBy or [ ]) == [ ]
      ) "Actual Budget must stay on-demand (not started at boot) on PCs"
    )
  )
  ++ lib.optionals (c.services.nym-vpnd.enable or false) (
    let
      nym = c.systemd.services.nym-vpnd or { };
      nymCfg = nym.serviceConfig or { };
    in
    check (c.systemd.services ? nym-vpnd) "services.nym-vpnd must define systemd service nym-vpnd"
    ++ lib.optionals c.services.nym-vpnd.onDemand (
      check (
        (nym.wantedBy or [ ]) == [ ]
      ) "nym-vpnd must not start at boot when services.nym-vpnd.onDemand"
    )
    ++ check (
      (nym.environment.NYM_DNS_MODULE or "") == "systemd"
    ) "nym-vpnd must set tunnel DNS through systemd-resolved (NYM_DNS_MODULE = systemd)"
    ++ check ((nymCfg.ProtectSystem or false) == "strict") "nym-vpnd must set ProtectSystem = strict"
    ++ check (
      (nymCfg.LogsDirectory or "") == "nym-vpnd"
    ) "nym-vpnd must set LogsDirectory = nym-vpnd under ProtectSystem = strict"
    ++ check ((nymCfg.NoNewPrivileges or false) == true) "nym-vpnd must set NoNewPrivileges"
    ++ check ((nymCfg.DevicePolicy or "auto") == "closed") "nym-vpnd must set DevicePolicy = closed"
    ++ check (builtins.elem "-/var/lib/sops-nix" (
      nymCfg.InaccessiblePaths or [ ]
    )) "nym-vpnd must not reach the host age key (/var/lib/sops-nix)"
  )
  ++ lib.optionals (c.systemd.services ? power-log) (
    let
      power = c.systemd.services.power-log.serviceConfig;
    in
    check ((power.PrivateNetwork or false) == true) "power-log must have no network (PrivateNetwork)"
    ++ check ((power.ProtectSystem or false) == "strict") "power-log must set ProtectSystem = strict"
    ++ check ((power.CapabilityBoundingSet or null) == "") "power-log must drop every capability"
    ++ check (
      (power.ReadWritePaths or [ ]) == [ "/var/log/power" ]
    ) "power-log may only write to /var/log/power"
  )
  ++ lib.optionals (c.systemd.services ? syncthing-gate) (
    check (
      builtins.elem "suspend.target" (c.systemd.services.syncthing-gate.wantedBy or [ ])
      && builtins.elem "suspend.target" (c.systemd.services.syncthing-gate.after or [ ])
    ) "syncthing-gate must run after suspend.target on resume (post-resume.target was removed)"
  )
  ++ lib.optionals (c.systemd.services ? set-framework-mic-gain) (
    check (
      builtins.elem "suspend.target" (c.systemd.services.set-framework-mic-gain.wantedBy or [ ])
      && builtins.elem "suspend.target" (c.systemd.services.set-framework-mic-gain.after or [ ])
    ) "set-framework-mic-gain must run after suspend.target on resume (post-resume.target was removed)"
  )
)
