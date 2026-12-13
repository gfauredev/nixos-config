{
  pkgs,
  ...
}: # Main laptop: Framework Laptop 13 Intel 12
{
  networking.hostName = "griffin";
  networking.hostId = "bbfdd0e2";

  imports = [
    ./. # Systems common defaults
    ./module/laptop.nix # Laptops specifics
    ./module/audio-priorities.nix # Personal USB audio & camera priorities
    ./module/secureboot.nix # Secure Boot (Lanzaboote)
    ./module/virtualization.nix # Virtualization tools
    # ./module/gaming.nix # Gaming
    # ./module/torrent.nix # On-demand qBittorrent + Autobrr
    ./module/finance.nix # On-demand Actual Budget + Caddy
    ./module/languagetool.nix # On-demand local LanguageTool server
    ./module/embedded.nix # Embedded dev & hardware udev rules
  ];

  filesystem = {
    espDevice = "/dev/disk/by-uuid/1D92-247E"; # FAT 32
    luksDevice = "/dev/disk/by-uuid/436884c6-7982-407c-b213-8d034a22f466"; # LUKS
    cryptrootDevice = "/dev/disk/by-uuid/7a87ac1f-33a3-415f-b339-2bba2c847c24"; # Btrfs
    disko.enable = false; # Installed by hand: keep the *Device paths above until the next reinstall
    impermanence.enable = false; # true: wipe / on every boot, keeping only /home and opt-in /persist state
  };

  boot = {
    loader.efi.canTouchEfiVariables = true; # Maintain UEFI NVRAM boot entries across BIOS updates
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

  services.fwupd.extraRemotes = [ "lvfs-testing" ]; # Necessary for Framework

  # Fix for too loud saturating internal Framework PCH microphone
  services.pipewire.wireplumber.extraConfig."51-framework-mic" = {
    "monitor.alsa.rules" = [
      {
        matches = [
          { "node.name" = "alsa_input.pci-0000_00_1f.3.analog-stereo"; }
        ];
        actions.update-props."api.alsa.soft-mixer" = true;
      }
    ];
  };
  systemd.services.set-framework-mic-gain = {
    description = "Set Framework microphone ALSA capture gain to 50%";
    wantedBy = [
      "sound.target"
      "multi-user.target"
      "post-resume.target"
    ];
    after = [
      "sound.target"
      "alsa-restore.service"
      "post-resume.target"
    ];
    unitConfig.ConditionPathExists = "/proc/asound/PCH";
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = false;
      ExecStart = "${pkgs.alsa-utils}/bin/amixer -c PCH set Capture 50%"; # HDA Intel PCH at 0x605d1b8000 irq 211
    };
  };

  environment.systemPackages = with pkgs; [
    framework-tool # Hardware related tools for framework laptops
  ];
}
