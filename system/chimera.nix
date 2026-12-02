{
  config,
  ...
}: # Secondary laptop: HP tent-like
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
    ./. # Systems defaults
    ./module/laptop.nix # Laptops specifics
    ./module/secureboot.nix # Secure Boot (Lanzaboote)
    # ./module/virtualization.nix # Virtualization tools
    ./module/torrent.nix # On-demand qBittorrent + Autobrr
    ./module/pentest.nix # Security auditing & packet analysis
    ./module/embedded.nix # Embedded dev & hardware udev rules
  ];

  boot = {
    kernelModules = [
      "kvm-intel"
    ];
    kernelParams = [ "resume_offset=TODO" ];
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

  fileSystems =
    let
      execHomes = map (u: u.home) (builtins.attrValues config.user-def.users);
      execDirs = [
        "author"
        ".arduino15"
        ".arduinoIDE"
        ".bun"
        ".cargo"
        ".npm"
        ".local/bin"
        ".local/share/bottles"
        ".local/share/containers"
        ".local/share/Steam"
        ".local/share/flatpak"
      ];
      execBind = path: {
        depends = [ "/home" ];
        device = path;
        fsType = "none"; # Bind mount
        options = [
          "bind" # Mount the directory on itself
          "exec" # Overrides 'noexec' from /home
          "nodev" # Security hardening
          "nosuid" # Security hardening
          "noatime" # Reduce writes (preserve SSDs)
          "nofail" # Don't fail if not present
        ];
      };
    in
    {
      "/".device = cryptroot; # System root
      "/boot".device = nvme0n1.p1; # ESP
      "/home".device = cryptroot; # Users homes
      "/var/log".device = cryptroot; # Logs
      "/nix".device = cryptroot; # Nix Store
      "/swap".device = cryptroot; # Contains the swapfile
    }
    // (builtins.listToAttrs (
      builtins.concatMap (
        home:
        map (dir: {
          name = "${home}/${dir}";
          value = execBind "${home}/${dir}";
        }) execDirs
      ) execHomes
    ));

  # services.fwupd.extraRemotes = [ "lvfs-testing" ];

  services.pipewire.wireplumber.extraConfig =
    let
      baseConfiguredPriority = 2500;
    in
    {
      "50-device-priorities" = {
        "monitor.alsa.rules" = [
          # Audio/Sink (Speakers/Headphones)
          # AfterShokz Loop 100
          {
            matches = [
              { "node.name" = "alsa_output.usb-0a12_AfterShokz_Loop_100-00.analog-stereo"; }
            ];
            actions.update-props."priority.session" = baseConfiguredPriority + 8;
          }
          # Built-in Audio
          {
            matches = [
              { "node.name" = "alsa_output.pci-0000_00_1f.3.analog-stereo"; }
            ];
            actions.update-props."priority.session" = baseConfiguredPriority + 4;
          }
          # Generic USB Audio
          {
            matches = [
              { "node.name" = "alsa_output.usb-Generic_USB_Audio_201604140001-00.analog-stereo"; }
            ];
            actions.update-props."priority.session" = baseConfiguredPriority + 2;
          }
          # Audio/Source (Microphones)
          # AfterShokz Loop 100
          {
            matches = [
              { "node.name" = "alsa_input.usb-0a12_AfterShokz_Loop_100-00.mono-fallback"; }
            ];
            actions.update-props."priority.session" = baseConfiguredPriority + 8;
          }
          # Creative Live! Cam Sync 1080p V2 Mic
          {
            matches = [
              {
                "node.name" =
                  "alsa_input.usb-Creative_Technology_Ltd._Creative_Live__Cam_Sync_1080p_V2_Creative_Live__Cam_Sync_1080p_V2_Audio-02.analog-stereo";
              }
            ];
            actions.update-props."priority.session" = baseConfiguredPriority + 4;
          }
          # Built-in Audio Mic
          {
            matches = [
              { "node.name" = "alsa_input.pci-0000_00_1f.3.analog-stereo"; }
            ];
            actions.update-props."priority.session" = baseConfiguredPriority + 2;
          }
          # Generic USB Audio Mic
          {
            matches = [
              { "node.name" = "alsa_input.usb-Generic_USB_Audio_201604140001-00.analog-stereo"; }
            ];
            actions.update-props."priority.session" = baseConfiguredPriority + 1;
          }
        ];
        # Video/Source (Cameras)
        "monitor.v4l2.rules" = [
          # Creative Live! Cam Sync 1080p V2
          {
            matches = [
              { "node.nick" = "Creative Live! Cam Sync 1080p V2"; }
            ];
            actions.update-props."priority.session" = baseConfiguredPriority + 8;
          }
          # Laptop Camera
          {
            matches = [
              { "node.nick" = "Laptop Camera"; }
            ];
            actions.update-props."priority.session" = baseConfiguredPriority + 4;
          }
        ];
      };
      "51-framework-mic" = {
        "monitor.alsa.rules" = [
          {
            matches = [
              {
                "node.name" = "~alsa_input.*analog-stereo"; # "alsa_input.pci-0000_00_1f.3.analog-stereo"
              }
            ];
            actions = {
              update-props = {
                "api.alsa.soft-mixer" = true;
              };
            };
          }
        ];
      };
    };
}
