{
  pkgs,
  config,
  ...
}: # Main laptop: Framework Laptop 13 Intel 12
let
  nvme0n1 = {
    p1 = "/dev/disk/by-uuid/1D92-247E"; # FAT 32
    p2 = "/dev/disk/by-uuid/436884c6-7982-407c-b213-8d034a22f466"; # LUKS
  };
  cryptroot = "/dev/disk/by-uuid/7a87ac1f-33a3-415f-b339-2bba2c847c24"; # Btrfs
in
{
  networking.hostName = "griffin";
  networking.hostId = "bbfdd0e2";

  imports = [
    ./. # Systems defaults
    ./module/laptop.nix # Laptops specifics
    ./module/secureboot.nix # Secure Boot (Lanzaboote)
    ./module/virtualization.nix # Virtualization tools
    ./module/gaming.nix # Gaming
    ./module/torrent.nix # On-demand qBittorrent + Autobrr
    ./module/finance.nix # On-demand Actual Budget + Caddy
    ./module/languagetool.nix # On-demand local LanguageTool server
    ./module/pentest.nix # Security auditing & packet analysis
    ./module/embedded.nix # Embedded dev & hardware udev rules
  ];

  boot = {
    kernelModules = [
      "kvm-intel"
      "snd-seq" # TEST relevance, used by musnix
      "snd-rawmidi" # TEST relevance, used by musnix
    ];
    kernelParams = [ "resume_offset=5776640" ];
    initrd = {
      availableKernelModules = [
        "xhci_pci"
        "thunderbolt"
        "nvme"
        # "usb_storage"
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
        ".local/share/containers" # Rootless Podman container overlays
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

  services.fwupd.extraRemotes = [ "lvfs-testing" ]; # Necessary for Framework

  # Device priorities & fixes for too loud saturating mic (kept in NixOS, single WirePlumber layer)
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
  systemd.services.set-framework-mic-gain = {
    description = "Set Framework microphone ALSA capture gain to 50%";
    wantedBy = [
      "sound.target"
      "multi-user.target"
      "suspend.target"
      "hibernate.target"
    ];
    after = [
      "sound.target"
      "alsa-restore.service"
      "suspend.target"
      "hibernate.target"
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
