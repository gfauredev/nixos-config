{
  lib,
  pkgs,
  ...
}: # Daily notification when the last complete backup (`back`, shell/script/backup.sh) is too old
let
  inherit (import ../../lib { inherit lib; }) readScript;
  backup-reminder = pkgs.writeShellApplication {
    name = "backup-reminder";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.libnotify
    ];
    runtimeEnv.BACKUP_MAX_DAYS = 7;
    text = readScript ./script/backup-reminder.sh;
  };
in
{
  systemd.user = {
    services.backup-reminder = {
      Unit = {
        Description = "Notify when the last backup is too old";
        After = [ "graphical-session.target" ]; # Notifications daemon
      };
      Service = {
        Type = "oneshot";
        ExecStart = lib.getExe backup-reminder;
      };
    };
    timers.backup-reminder = {
      Unit = {
        Description = "Check the age of the last backup every evening";
        PartOf = [ "graphical-session.target" ];
      };
      Timer = {
        OnCalendar = "19:00";
        Persistent = true; # At the next login if the computer was off
      };
      Install.WantedBy = [ "graphical-session.target" ];
    };
  };
}
