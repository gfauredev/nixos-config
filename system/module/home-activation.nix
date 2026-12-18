{ lib, pkgs, ... }: # Activate the Home Manager homes the live ISO installer (cfg) pre-installed, at the first boot
let
  inherit (import ../../lib { inherit lib; }) readScript;
  # cfg copies each USER@HOST activation package into the target store, protected by this garbage collector root
  gcroots = "/nix/var/nix/gcroots";
  prefix = "${gcroots}/home-manager-";
in
{
  systemd.services.home-manager-first-activation = {
    description = "Activate Home Manager homes pre-installed by the live ISO installer";
    wantedBy = [ "multi-user.target" ];
    before = [ "systemd-user-sessions.service" ]; # Homes ready before any login
    after = [
      "local-fs.target"
      "nix-daemon.socket"
    ];
    wants = [ "nix-daemon.socket" ]; # Home Manager registers its profile generation through the daemon
    unitConfig.ConditionPathExistsGlob = "${prefix}*"; # No-op once every home is activated
    path = [ pkgs.util-linux ]; # runuser
    serviceConfig = {
      Type = "oneshot";
      TimeoutStartSec = "15min";
    };
    environment.PREFIX = prefix;
    script = readScript ./script/home-manager-first-activation.sh;
  };
}
