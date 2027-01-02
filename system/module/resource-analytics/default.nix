{
  config,
  lib,
  pkgs,
  ...
}: # Month-long per-process resource recording, ranked by `resource-report` to find what to optimize first
let
  inherit (import ../../../lib { inherit lib; }) flakeIgnore readScript;
  atop = config.programs.atop.package;
  retentionDays = 35; # A full month to compare, whatever the month length
  powerLogDir = "/var/log/power";

  power-log = pkgs.writeShellApplication {
    name = "power-log";
    runtimeInputs = [ pkgs.coreutils ];
    text = readScript ./script/power-log.sh;
  };

  resource-report = pkgs.writeShellApplication {
    name = "resource-report";
    runtimeEnv.ATOP_BIN = lib.getExe' atop "atop";
    text = ''
      exec ${
        pkgs.writers.writePython3 "resource-report" { inherit flakeIgnore; } (
          builtins.readFile ./script/resource-report.py
        )
      } --power-dir ${powerLogDir} "$@"
    '';
  };

  # NixOS modprobe only looks in the booted system's modules: after a switch adding netatop (or a
  # rebuild of it) for the same kernel, only the new generation has it. If neither matches the running
  # kernel (upgraded, not rebooted yet), skip netatop until reboot instead of failing the activation
  netatop-load = pkgs.writeShellScript "netatop-load" ''
    ${pkgs.kmod}/bin/modprobe netatop 2>/dev/null && exit 0
    MODULE_DIR=/run/current-system/kernel-modules/lib/modules ${pkgs.kmod}/bin/modprobe netatop && exit 0
    echo "No netatop module for running kernel $(${pkgs.coreutils}/bin/uname -r), reboot to enable" >&2
    exit 1 # ExecCondition: skipped, not failed
  '';
in
{
  # atop: per-process CPU, memory, disk & network (netatop) every 10 minutes, exited processes included
  # (atopacct). Raw logs in /var/log/atop: replay with `atop -r /var/log/atop/atop_YYYYMMDD`
  programs.atop = {
    enable = true;
    netatop.enable = true; # Per-process network (out-of-tree kernel module, taints the kernel "O")
    atopService.enable = true;
    atopRotateTimer.enable = true; # New file per day
    atopacctService.enable = true;
  };

  # Cumulative CPU energy counters (RAPL) and battery draw every minute. RAPL is root-only against
  # high-frequency side channels: minute-level totals are harmless, so the log stays world-readable
  systemd = {
    services = {
      atop.environment = {
        LOGOPTS = "-K"; # Read netatop counters, atop 2.13 ignores them otherwise
        LOGGENERATIONS = toString retentionDays;
      };
      netatop.serviceConfig = {
        ExecStartPre = [ "" ]; # Replace upstream unit's bare modprobe
        ExecCondition = netatop-load;
        ExecStopPost = [
          ""
          "-${pkgs.kmod}/bin/rmmod netatop" # Not loaded if skipped
        ];
      };
      power-log = {
        description = "Log RAPL energy counters and battery power";
        environment.POWER_LOG_DIR = powerLogDir;
        serviceConfig = {
          Type = "oneshot";
          ExecStart = lib.getExe power-log;
          CapabilityBoundingSet = "";
          DevicePolicy = "closed";
          IPAddressDeny = "any";
          LockPersonality = true;
          MemoryDenyWriteExecute = true;
          NoNewPrivileges = true;
          PrivateDevices = true;
          PrivateNetwork = true;
          PrivateTmp = true;
          ProtectClock = true;
          ProtectControlGroups = true;
          ProtectHome = true;
          ProtectHostname = true;
          ProtectKernelLogs = true;
          ProtectKernelModules = true;
          ProtectKernelTunables = true; # /sys stays readable
          ProtectSystem = "strict";
          ReadWritePaths = [ powerLogDir ];
          RestrictAddressFamilies = "none";
          RestrictNamespaces = true;
          RestrictRealtime = true;
          RestrictSUIDSGID = true;
          SystemCallArchitectures = "native";
          SystemCallFilter = [ "@system-service" ];
          UMask = "0022";
        };
      };
    };
    timers.power-log = {
      description = "Log RAPL energy counters and battery power every minute";
      wantedBy = [ "timers.target" ];
      timerConfig = {
        OnBootSec = "1min";
        OnUnitActiveSec = "1min";
        AccuracySec = "5s"; # Let the timer coalesce with other wakeups
      };
    };
    tmpfiles.rules = [ "d ${powerLogDir} 0755 root root m:${toString retentionDays}d" ]; # By modification time

    # Per-unit block I/O counters for user session apps too (resource-report): system units already
    # have them (NixOS DefaultIOAccounting), but user@.service has no io controller to hand down
    services."user@".serviceConfig.Delegate = "pids memory cpu io"; # Upstream: pids memory cpu
    user.settings.Manager.DefaultIOAccounting = true;
  };

  environment.systemPackages = [ resource-report ];
}
