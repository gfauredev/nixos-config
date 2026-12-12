_: # Secondary laptop: HP tent-like
{
  networking.hostName = "chimera";
  networking.hostId = "cacabaca";

  imports = [
    ./. # Systems common defaults
    ./module/laptop.nix # Laptops specifics
    ./module/audio-priorities.nix # Personal USB audio & camera priorities
    ./module/secureboot.nix # Secure Boot (Lanzaboote)
    # ./module/virtualization.nix # Virtualization tools
    ./module/torrent.nix # On-demand qBittorrent + Autobrr
    ./module/embedded.nix # Embedded dev & hardware udev rules
  ];

  filesystem = {
    espDevice = "/dev/disk/by-uuid/TODO"; # FAT 32
    luksDevice = "/dev/disk/by-uuid/TODO"; # LUKS
    cryptrootDevice = "/dev/disk/by-uuid/TODO"; # Btrfs
    impermanence.enable = false; # true: wipe / on every boot, keeping only /home and opt-in /persist state
  };

  boot = {
    kernelModules = [ "kvm-intel" ];
    initrd.availableKernelModules = [
      "xhci_pci"
      "thunderbolt"
      "nvme"
      "uas"
      "sd_mod"
    ];
  };
  hardware.cpu.intel.updateMicrocode = true; # Intel CPU…

  # services.fwupd.extraRemotes = [ "lvfs-testing" ];
}
