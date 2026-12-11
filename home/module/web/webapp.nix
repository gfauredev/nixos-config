{
  config,
  lib,
  options,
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

  ffExec =
    app:
    let
      cid = containers.${app.container}.id;
    in
    "${config.browser.command} -taskbar-tab ${app.uuid} -new-window ${app.url} -profile ${firefoxProfileDir} -container ${toString cid}";

  crExec =
    id: app:
    "${config.browser.alt.command} --app=${app.url} --profile-directory=${app.container} --class=webapp-cr-${id}";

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
        StartupWMClass = "org.mozilla.firefox.webapp-${app.uuid}";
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
      exec = crExec id app;
      terminal = false;
      type = "Application";
      settings = {
        StartupNotify = "true";
        StartupWMClass = "webapp-cr-${id}";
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
