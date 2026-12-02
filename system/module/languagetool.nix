{
  lib,
  pkgs,
  ...
}: # On-demand local LanguageTool server (start with `lt`, auto-stops on logout)
let
  lt-cmd = pkgs.writeShellScriptBin "lt" ''
    set -eu
    case "''${1:-on}" in
    on | start)
      exec ${pkgs.systemd}/bin/systemctl --user start languagetool-session.service
      ;;
    off | stop)
      exec ${pkgs.systemd}/bin/systemctl --user stop languagetool-session.service
      ;;
    status)
      ${pkgs.systemd}/bin/systemctl --user is-active languagetool-session.service || true
      ${pkgs.systemd}/bin/systemctl is-active languagetool.service || true
      ;;
    *)
      printf 'Usage: lt [on|off|status]\n' >&2
      exit 2
      ;;
    esac
  '';
in
{
  services.languagetool = {
    enable = true;
    allowOrigin = "*"; # Needed for Firefox LanguageTool WebExtension talking to localhost
  };

  # Do not start at boot (avoids always-on JVM RAM usage); activate on demand via `lt` until logout
  systemd = {
    services.languagetool.wantedBy = lib.mkForce [ ];
    user.services.languagetool-session = {
      description = "Run LanguageTool server until logout";
      partOf = [ "graphical-session.target" ];
      serviceConfig = {
        Type = "oneshot";
        RemainAfterExit = true;
        ExecStart = "${pkgs.systemd}/bin/systemctl start languagetool.service";
        ExecStop = "${pkgs.systemd}/bin/systemctl stop languagetool.service";
      };
    };
  };

  security.polkit.extraConfig = ''
    polkit.addRule(function(action, subject) {
      if (
        action.id == "org.freedesktop.systemd1.manage-units" &&
        action.lookup("unit") == "languagetool.service" &&
        subject.isInGroup("wheel")
      ) {
        if (action.lookup("verb") == "stop" || (subject.active && subject.local)) {
          return polkit.Result.YES;
        }
      }
    });
  '';

  environment.systemPackages = [ lt-cmd ];
}
