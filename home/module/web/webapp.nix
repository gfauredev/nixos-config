{
  config,
  lib,
  options,
  pkgs,
  ...
}: # Declarative web apps as both Firefox Taskbar Tabs (in Containers) and Chromium PWAs to compare
let
  firefoxProfileDir = "${config.programs.firefox.configPath}/${config.user.name}";
  containers = config.programs.firefox.profiles.${config.user.name}.containers;

  # Web apps without a native (non-Electron) desktop app
  webapps = {
    protonmail = {
      name = "ProtonMail";
      genericName = "Webmail";
      comment = "ProtonMail encrypted email web app";
      url = "https://mail.proton.me";
      container = "perso";
      uuid = "11b5f0a1-7e3c-4a12-9b10-000000000001";
      icon = "mail-unread";
      categories = [
        "Network"
        "Email"
      ];
      keywords = [
        "email"
        "mail"
        "proton"
        "pim"
      ];
    };
    framagenda = {
      name = "Framagenda";
      genericName = "Calendar";
      comment = "Framagenda online calendar & tasks web app";
      url = "https://framagenda.org";
      container = "perso";
      uuid = "11b5f0a1-7e3c-4a12-9b10-000000000002";
      icon = "office-calendar";
      categories = [
        "Office"
        "Calendar"
      ];
      keywords = [
        "calendar"
        "agenda"
        "framagenda"
        "pim"
      ];
    };
    discord = {
      name = "Discord";
      genericName = "Chat";
      comment = "Discord voice & text chat web app";
      url = "https://discord.com";
      container = "discord";
      uuid = "11b5f0a1-7e3c-4a12-9b10-000000000003";
      icon = "internet-chat";
      categories = [
        "Network"
        "Chat"
        "InstantMessaging"
      ];
      keywords = [
        "chat"
        "voice"
        "discord"
        "messaging"
      ];
    };
    fluxer = {
      name = "Fluxer";
      genericName = "Chat";
      comment = "Fluxer messaging web app";
      url = "https://fluxer.com";
      container = "fluxer";
      uuid = "11b5f0a1-7e3c-4a12-9b10-000000000004";
      icon = "internet-chat";
      categories = [
        "Network"
        "Chat"
        "InstantMessaging"
      ];
      keywords = [
        "chat"
        "fluxer"
        "messaging"
      ];
    };
    whatsapp = {
      name = "WhatsApp";
      genericName = "Messaging";
      comment = "WhatsApp Web messaging app";
      url = "https://web.whatsapp.com";
      container = "whatsapp";
      uuid = "11b5f0a1-7e3c-4a12-9b10-000000000005";
      icon = "internet-chat";
      categories = [
        "Network"
        "Chat"
        "InstantMessaging"
      ];
      keywords = [
        "chat"
        "whatsapp"
        "messaging"
      ];
    };
    teams = {
      name = "Teams";
      genericName = "Video Conferencing";
      comment = "Microsoft Teams web app";
      url = "https://teams.cloud.microsoft";
      container = "teams";
      uuid = "11b5f0a1-7e3c-4a12-9b10-000000000006";
      icon = "internet-chat";
      categories = [
        "Network"
        "Chat"
        "VideoConference"
      ];
      keywords = [
        "teams"
        "microsoft"
        "meeting"
        "work"
      ];
    };
    actual = {
      name = "Actual Budget";
      genericName = "Personal Finance";
      comment = "Local Actual Budget (start local server with `finance`)";
      url = "https://actual.localhost";
      container = "bank";
      uuid = "11b5f0a1-7e3c-4a12-9b10-000000000007";
      icon = "accessories-calculator";
      categories = [
        "Office"
        "Finance"
      ];
      keywords = [
        "actual"
        "budget"
        "finance"
        "money"
      ];
    };
    actual-demo = {
      name = "Actual Budget Demo";
      genericName = "Personal Finance";
      comment = "Actual Budget hosted demo web app";
      url = "https://demo.actualbudget.org";
      container = "bank";
      uuid = "11b5f0a1-7e3c-4a12-9b10-000000000008";
      icon = "accessories-calculator";
      categories = [
        "Office"
        "Finance"
      ];
      keywords = [
        "actual"
        "budget"
        "finance"
        "demo"
      ];
    };
  };

  # Scheme-less host and path of a web app URL (path without query nor fragment, "" when absent)
  urlParts =
    url:
    let
      m = builtins.match "^https?://([^/?#]+)([^?#]*).*$" url;
    in
    {
      host = builtins.elemAt m 0;
      path = builtins.elemAt m 1;
    };

  # Window classes (Wayland app IDs), which Vicinae matches against StartupWMClass to switch to open windows
  # Firefox: "<GLib program name>.webapp-<Taskbar Tab ID>", the ID being one from its taskbartabs.json registry
  ffClass = app: "firefox.webapp-${app.uuid}";
  # Chromium ignores --class on Wayland: "chrome-<host>_<path, / → _>-<profile directory>"
  crClass =
    app:
    let
      inherit (urlParts app.url) host path;
    in
    "chrome-${host}_${
      builtins.replaceStrings [ "/" ] [ "_" ] (if path == "" then "/" else path)
    }-${app.container}";

  # Firefox ignores an unknown -taskbar-tab ID and registers the web app under a random one (hence a random window
  # class): register them with our fixed UUIDs instead, replacing any entry Firefox made for the same URL & container
  ffRegistry = pkgs.writeText "taskbartabs-webapps.json" (
    builtins.toJSON (
      lib.mapAttrsToList (_: app: {
        id = app.uuid;
        scopes = [ { hostname = (urlParts app.url).host; } ];
        userContextId = containers.${app.container}.id;
        startUrl = app.url;
        inherit (app) name;
      }) webapps
    )
  );

  ffExec =
    app:
    let
      cid = containers.${app.container}.id;
    in
    "${config.browser.command} -taskbar-tab ${app.uuid} -new-window ${app.url} -profile ${firefoxProfileDir} -container ${toString cid}";

  crExec = app: "${config.browser.alt.command} --app=${app.url} --profile-directory=${app.container}";

  firefoxEntries = lib.mapAttrs' (
    id: app:
    lib.nameValuePair "webapp-ff-${id}" {
      name = "${app.name} (Firefox)";
      inherit (app) genericName icon categories;
      comment = "${app.comment} [Firefox Taskbar Tab: ${app.container}]";
      exec = ffExec app;
      terminal = false;
      type = "Application";
      settings = {
        StartupNotify = "true";
        StartupWMClass = ffClass app;
        Keywords =
          lib.concatStringsSep ";" (
            app.keywords
            ++ [
              "firefox"
              "webapp"
              "taskbar"
            ]
          )
          + ";";
      };
    }
  ) webapps;

  chromiumEntries = lib.mapAttrs' (
    id: app:
    lib.nameValuePair "webapp-cr-${id}" {
      name = "${app.name} (Chromium)";
      inherit (app) genericName icon categories;
      comment = "${app.comment} [Chromium PWA: ${app.container}]";
      exec = crExec app;
      terminal = false;
      type = "Application";
      settings = {
        StartupNotify = "true";
        StartupWMClass = crClass app;
        Keywords =
          lib.concatStringsSep ";" (
            app.keywords
            ++ [
              "chromium"
              "pwa"
              "webapp"
            ]
          )
          + ";";
      };
    }
  ) webapps;
in
{
  config = {
    xdg.desktopEntries = firefoxEntries // chromiumEntries;
    # Firefox rewrites this file from memory: restart it after a change to the web apps
    home.activation.firefoxTaskbarTabs = lib.hm.dag.entryAfter [ "linkGeneration" ] ''
      registry=${lib.escapeShellArg "${firefoxProfileDir}/taskbartabs/taskbartabs.json"}
      jq=${lib.getExe pkgs.jq}
      current='{"version":1,"taskbarTabs":[]}'
      if [ -s "$registry" ]; then current=$(cat "$registry"); fi
      if updated=$(printf '%s' "$current" | $jq -c --slurpfile ours ${ffRegistry} '
        $ours[0] as $o
        | .taskbarTabs = [
            (.taskbarTabs // [])[]
            | select(. as $t | $o | all(.id != $t.id and (.startUrl != $t.startUrl or .userContextId != $t.userContextId)))
          ] + $o
      '); then
        if [ "$updated" != "$(printf '%s' "$current" | $jq -c .)" ]; then
          run mkdir -p "$(dirname "$registry")"
          run --quiet ${pkgs.coreutils}/bin/install -m 600 /dev/stdin "$registry" <<<"$updated"
        fi
      else
        warnEcho "Unreadable $registry: web app windows keep Firefox's random IDs"
      fi
    '';
  }
  // lib.optionalAttrs (options ? organization) {
    organization = {
      email = {
        entry = lib.mkDefault "webapp-ff-protonmail";
        cmd = lib.mkDefault (ffExec webapps.protonmail);
      };
      calendar = {
        entry = lib.mkDefault "webapp-ff-framagenda";
        cmd = lib.mkDefault (ffExec webapps.framagenda);
      };
    };
  };
}
