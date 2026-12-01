{
  pkgs,
  config,
  ...
}: # My main laptop, a Framework Laptop 13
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
    ./module/virtualization.nix # Virtualization tools
    ./module/gaming.nix # Gaming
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
      execHomes = [ config.user-def.users.gf.home ]; # TODO Generalized for each user of user-def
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
        ".local/share/zed" # Zed extensions, LSPs and remote server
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

  # Fixes for too loud saturating mic
  services.pipewire.wireplumber.extraConfig."51-framework-mic" = {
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
