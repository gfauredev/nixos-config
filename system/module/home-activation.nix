{ pkgs, ... }: # Activate the Home Manager homes the live ISO installer (cfg) pre-installed, at the first boot
let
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
    script = ''
      failed=0
      for root in ${prefix}*; do
        [ -e "$root/activate" ] || continue
        user=''${root#${prefix}}
        if ! id "$user" >/dev/null 2>&1; then
          echo "No user $user, skipping $root"
          continue
        fi
        echo "Activating the Home Manager home of $user ($(readlink "$root"))"
        # Login environment of the user, files in the way are kept with a suffix instead of failing
        if runuser -l "$user" -c "HOME_MANAGER_BACKUP_EXT=before-home-manager $root/activate"; then
          rm "$root" # Home Manager’s own profile now keeps it from garbage collection
        else
          echo "Activation of $user's home failed, retried at next boot, or run as $user: $(readlink "$root")/activate"
          failed=1
        fi
      done
      exit "$failed"
    '';
  };
}
