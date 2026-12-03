{ lib, pkgs }:
{
  name,
  cmdName ? name,
  units,
  description,
  onDemand ? true,
}:
let
  unitList = lib.concatStringsSep " " units;
  polkitCond = lib.concatMapStringsSep " || " (u: ''action.lookup("unit") == "${u}"'') units;
  cliCmd = pkgs.writeShellApplication {
    name = cmdName;
    runtimeInputs = [ pkgs.systemd ];
    text = ''
      case "''${1:-on}" in
      on | start)
        exec systemctl --user start ${name}-session.service
        ;;
      off | stop)
        exec systemctl --user stop ${name}-session.service
        ;;
      status)
        systemctl --user is-active ${name}-session.service || true
        systemctl is-active ${unitList} || true
        ;;
      *)
        printf 'Usage: %s [on|off|status]\n' "${cmdName}" >&2
        exit 2
        ;;
      esac
    '';
  };
in
lib.mkIf onDemand {
  systemd = {
    services = lib.genAttrs (map (lib.removeSuffix ".service") units) (_: {
      wantedBy = lib.mkForce [ ];
    });
    user.services."${name}-session" = {
      inherit description;
      partOf = [ "graphical-session.target" ];
      serviceConfig = {
        Type = "oneshot";
        RemainAfterExit = true;
        ExecStart = "${pkgs.systemd}/bin/systemctl start ${unitList}";
        ExecStop = "${pkgs.systemd}/bin/systemctl stop ${unitList}";
      };
    };
  };

  security.polkit.extraConfig = ''
    polkit.addRule(function(action, subject) {
      if (
        action.id == "org.freedesktop.systemd1.manage-units" &&
        (${polkitCond}) &&
        subject.isInGroup("wheel")
      ) {
        if (action.lookup("verb") == "stop" || (subject.active && subject.local)) {
          return polkit.Result.YES;
        }
      }
    });
  '';

  environment.systemPackages = [ cliCmd ];
}
