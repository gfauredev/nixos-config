{ pkgs, ... }:
{
  virtualisation = {
    libvirtd.enable = true; # KVM/QEMU daemon
    podman.enable = true;
    docker.enable = false; # INSECURE
    virtualbox.host.enable = false;
    spiceUSBRedirection.enable = true; # Allow pass USB devices to VM
    libvirtd = {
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

  programs.virt-manager.enable = true; # Libvirt GUI, prefer serial

  # Only expose DHCP and DNS to VMs on virbr0 instead of trusting the whole bridge
  networking.firewall.interfaces.virbr0 = {
    allowedUDPPorts = [
      53
      67
    ];
    allowedTCPPorts = [ 53 ];
  };

  # Allow rootful Podman container overlays to execute binaries despite noexec on /
  # fileSystems."/var/lib/containers" = {
  #   depends = [ "/" ];
  #   device = "/var/lib/containers";
  #   fsType = "none";
  #   options = [
  #     "bind"
  #     "exec"
  #     "nodev"
  #     "nosuid"
  #     "noatime"
  #     "nofail"
  #   ];
  # };

  systemd.tmpfiles.rules = [
    # "d /var/lib/containers 0755 root root -"
    "d /var/lib/libvirt 0755 root root -"
    "h /var/lib/libvirt - - - - +C"
    "d /var/lib/libvirt/images 0711 root root -"
    "h /var/lib/libvirt/images - - - - +C"
  ];

  boot = {
    kernelParams = [
      "intel_iommu=on"
      "iommu=pt"
    ];
    extraModprobeConfig = ''
      options kvm ignore_msrs=1
    '';
  };

  environment.systemPackages = with pkgs; [
    # gvisor # Sandbox runtime for containers
    # gvproxy
    # cloud-init # Cloud instance initialization tool
    podman-compose # YAML files defining container(s)
  ];
}
