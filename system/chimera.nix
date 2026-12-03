{ ... }: # Secondary laptop: HP tent-like
let
  nvme0n1 = {
    p1 = "/dev/disk/by-uuid/TODO"; # FAT 32
    p2 = "/dev/disk/by-uuid/TODO"; # LUKS
  };
  cryptroot = "/dev/disk/by-uuid/TODO"; # Btrfs
in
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

  boot = {
    kernelModules = [
      "kvm-intel"
    ];
    initrd = {
      availableKernelModules = [
        "xhci_pci"
        "thunderbolt"
        "nvme"
        "uas"
        "sd_mod"
      ];
      luks.devices."cryptroot".device = nvme0n1.p2;
    };
    resumeDevice = cryptroot;
  };
  hardware.cpu.intel.updateMicrocode = true; # Intel CPU…

  fileSystems = {
    "/".device = cryptroot; # System root
    "/boot".device = nvme0n1.p1; # ESP
    "/home".device = cryptroot; # Users homes
    "/var/log".device = cryptroot; # Logs
    "/nix".device = cryptroot; # Nix Store
    "/swap".device = cryptroot; # Contains the swapfile
  };

  # services.fwupd.extraRemotes = [ "lvfs-testing" ];
}
