{ lib, pkgs }:
{
  name,
  cmdName ? name,
  units,
  description,
  onDemand ? true,
}:
let
  inherit (import ../../lib { inherit lib; }) readScript;
  unitList = lib.concatStringsSep " " units;
  polkitCond = lib.concatMapStringsSep " || " (u: ''action.lookup("unit") == "${u}"'') units;
  cliCmd = pkgs.writeShellApplication {
    name = cmdName;
    runtimeInputs = [ pkgs.systemd ];
    runtimeEnv = {
      CMD_NAME = cmdName;
      SESSION_UNIT = "${name}-session.service";
      SYSTEM_UNITS = unitList;
    };
    text = readScript ./script/on-demand.sh;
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

  # The session service's systemctl runs in the user manager (user@.service), outside any
  # logind session, so polkit always sees it as inactive and remote: gating on
  # subject.active/subject.local denies every start. Limit by group, unit and verb instead.
  security.polkit.extraConfig = ''
    polkit.addRule(function(action, subject) {
      if (
        action.id == "org.freedesktop.systemd1.manage-units" &&
        (${polkitCond}) &&
        subject.isInGroup("wheel")
      ) {
        var verb = action.lookup("verb");
        if (verb == "start" || verb == "stop" || verb == "restart") {
          return polkit.Result.YES;
        }
      }
    });
  '';

  environment.systemPackages = [ cliCmd ];
}
