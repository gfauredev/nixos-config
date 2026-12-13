_: # Multipurpose cluster
{
  networking.hostName = "cerberus";
  networking.hostId = "abacabca";

  imports = [
    ./. # Systems common defaults
    ./module/server.nix # Server specifics
    ./module/secureboot.nix # Secure Boot (Lanzaboote)
    ./module/virtualization.nix # Virtualization tools
    ./module/torrent.nix # On-demand qBittorrent + Autobrr
  ];

  # Partitions declared by disko (system/module/filesystem.nix): set filesystem.disk.{model,serial} in private config
  filesystem = {
    impermanence.enable = false; # true: wipe / on every boot, keeping only /home and opt-in /persist state
  };

  boot = {
    kernelModules = [ "kvm-intel" ];
    initrd.availableKernelModules = [
      "xhci_pci"
      "nvme"
      "uas"
      "sd_mod"
    ];
  };
  hardware.cpu.intel.updateMicrocode = true; # Intel CPU…

  # services.fwupd.extraRemotes = [ "lvfs-testing" ];
}
