{
  config,
  lib,
  pkgs,
  ...
}:
{
  virtualisation = {
    libvirtd.enable = true; # KVM/QEMU daemon
    podman.enable = true;
    docker.enable = false; # INSECURE
    virtualbox.host.enable = false;
    spiceUSBRedirection.enable = lib.mkIf (!config.isServer) true; # Allow pass USB devices to VM on desktops
    libvirtd = {
      firewallBackend = "nftables"; # Match host networking.nftables backend directly
      qemu = {
        swtpm.enable = true; # Software emulated TPM
        vhostUserPackages = with pkgs; [ virtiofsd ];
      };
      onBoot = "ignore"; # Do not auto start by default
      parallelShutdown = 4; # Shutdown up to 4 VMs in parallel
    };
    podman = {
      dockerCompat = true;
      dockerSocket.enable = false; # INSECURE
      defaultNetwork.settings.dns_enabled = true;
    };
    containers.containersConf.settings = {
      engine.runtimes = {
        runsc = [ "${pkgs.gvisor}/bin/runsc" ];
      };
    };
  };

  programs.virt-manager.enable = lib.mkIf (!config.isServer) true; # Libvirt GUI on desktops only

  # Only expose DHCP and DNS to VMs on virbr0 instead of trusting the whole bridge
  networking.firewall.interfaces.virbr0 = {
    allowedUDPPorts = [
      53
      67
    ];
    allowedTCPPorts = [ 53 ];
  };

  # Authorize @wheel for libvirt via polkit prompt (cached per session) instead of passwordless libvirtd group
  security.polkit.extraConfig = ''
    polkit.addRule(function(action, subject) {
      if (action.id == "org.libvirt.unix.manage" && subject.isInGroup("wheel")) {
        return polkit.Result.AUTH_ADMIN_KEEP;
      }
    });
  '';
  # Rootful Podman is intentionally unsupported (no /var/lib/containers exec bind mount); use rootless Podman
  filesystem.execHomeDirs = [ ".local/share/containers" ];

  systemd = {
    # Socket-activate libvirtd (libvirtd.socket is enabled by default; daemon exits after 120s idle)
    services.libvirtd.wantedBy = lib.mkForce [ ];
    tmpfiles.rules = [
      "d /var/lib/libvirt 0755 root root -"
      "h /var/lib/libvirt - - - - +C"
      "d /var/lib/libvirt/images 2775 root wheel -" # @wheel manages images without sudo, others only read
      "h /var/lib/libvirt/images - - - - +C"
      "z /var/lib/libvirt/images/* ~2775 - wheel -" # Images libvirt creates are 0600 (~ keeps files non-executable)
    ];
  };

  boot = {
    kernelParams = lib.optionals config.hardware.cpu.intel.updateMicrocode [
      "intel_iommu=on"
    ];
    extraModprobeConfig = ''
      options kvm ignore_msrs=1
    '';
  };

  environment.systemPackages = with pkgs; [
    podman-compose # YAML files defining containers combinations
  ];
}
