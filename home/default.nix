{
  config,
  pkgs,
  pkgs-unstable,
  lib,
  ...
}: # Headless base Home Manager configuration (shared by servers and desktops)
let
  inherit (config.lib.sandbox) mkCli mkIsolatedCli;
  proton-drive-pkg = pkgs.callPackage ./module/proton-drive.nix { };

  chawan-sandboxed = mkIsolatedCli (
    { sloth, ... }:
    {
      app = {
        package = pkgs.chawan;
        extraEntrypoints = [ "/bin/mancha" ];
      };
      flatpak.appId = "net.sr.bpt.chawan";
      bubblewrap.bind.rw = [
        (sloth.mkdir (sloth.concat' sloth.xdgConfigHome "/chawan"))
        (sloth.mkdir (sloth.concat' sloth.xdgCacheHome "/chawan"))
      ];
    }
  );

  proton-drive-sandboxed = mkCli (
    { sloth, ... }:
    {
      app.package = proton-drive-pkg;
      flatpak.appId = "me.proton.DriveCLI";
      dbus = {
        enable = true;
        policies = {
          # Use XDG Secret portal (per-app key via libsecret + /.flatpak-info) instead of unrestricted org.freedesktop.secrets
          "org.freedesktop.portal.Desktop" = "talk";
        };
      };
      bubblewrap.bind.rw = [
        (sloth.mkdir (sloth.concat' sloth.xdgConfigHome "/proton-drive"))
        (sloth.mkdir (sloth.concat' sloth.xdgDataHome "/proton-drive"))
        [
          (sloth.mkdir (sloth.concat' sloth.xdgDataHome "/proton-drive/keyrings"))
          (sloth.concat' sloth.xdgDataHome "/keyrings")
        ]
        (sloth.mkdir (sloth.concat' sloth.xdgCacheHome "/proton-drive"))
        (sloth.mkdir (sloth.concat' sloth.homeDir "/author"))
        (sloth.mkdir (sloth.concat' sloth.homeDir "/collect"))
        (sloth.mkdir (sloth.concat' sloth.homeDir "/shelve"))
      ];
    }
  );
in
{
  programs.home-manager.enable = true; # MANDATORY
  news.display = "notify"; # Notify for new home manager options
  manual = {
    html.enable = false;
    json.enable = false;
    manpages.enable = true;
  };

  imports = [
    ./options.nix # Homes default options
    ./module/sandbox.nix # NixPak bubblewrap sandboxing helpers
    ./module/shell # Interactive POSIX shell(s)
    ./module/editor # CLI and GUI text editors
  ];

  home = {
    username = config.user.name;
    homeDirectory = config.user.home;
    sessionVariables = {
      XDG_DESKTOP_DIR = config.user.home;
      XDG_DOCUMENTS_DIR = "${config.user.home}/collect";
      XDG_MUSIC_DIR = "${config.user.home}/collect";
      XDG_PICTURES_DIR = "${config.user.home}/image";
      XDG_VIDEOS_DIR = "${config.user.home}/image";
      XDG_DOWNLOAD_DIR = "${config.user.home}"; # Consider ephemeral (RAM-backed) dir
      XDG_PUBLICSHARE_DIR = "${config.user.home}";
      CARAPACE_BRIDGES = "fish,bash";
    };
    enableNixpkgsReleaseCheck = true; # May become annoying around releases
  };

  xdg = {
    enable = true;
    userDirs = {
      enable = true;
      createDirectories = false;
      setSessionVariables = false; # Already set in home.sessionVariables
      desktop = config.user.home;
      documents = "${config.user.home}/collect";
      music = "${config.user.home}/collect";
      pictures = "${config.user.home}/image";
      videos = "${config.user.home}/image";
      download = config.user.home;
      publicShare = config.user.home;
    };
    configFile = {
      "ltex/fr.dict".source = config.lib.file.mkOutOfStoreSymlink "${config.location}/dict/fr";
      "ltex/en-GB.dict".source = config.lib.file.mkOutOfStoreSymlink "${config.location}/dict/en";
      "ltex/en-US.dict".source = config.lib.file.mkOutOfStoreSymlink "${config.location}/dict/en";
    };
  };

  home.packages =
    with pkgs;
    [
      pre-commit # Git hook manager
      fuc # Perf cpz rmz
      scc # Better alternative to cloc for counting lines of code
      nixpkgs-review # Quickly review pull requests to nixpkgs
      watchexec # Run command when file changes
      hyperfine # Benchmark commands
      commitlint-rs # Be consistent in commit messages
      worktrunk # Git worktree management
      chawan-sandboxed # Sandboxed modern terminal web browser
      # kalker # Calculator
    ] # Passwords & Secrets
    ++ [
      gitleaks # Discover secrets in Git repo (wired in .pre-commit-config.yaml)
      git-filter-repo # Quickly rewrite history
    ] # Storage & Backup & Encryption
    ++ [
      restic # Efficient backup tool
      rustic # Restic compatible pure Rust backup tool TEST me
      testdisk # Recover deleted files
      exfatprogs # Tools for exfat FS
      proton-drive-sandboxed # Sandboxed Proton Drive CLI
      imagemagick # CLI image edition
      mediainfo # info about audio or video
      exiftool # Edit EXIF
      pkgs-unstable._7zz-rar # Extracts archives & VM disk images (qcow2/vmdk/vhd/ext4/ntfs)
      samba
      qemu-utils # Lightweight qemu-nbd / qemu-img to mount VM disk images (replaces libguestfs-with-appliance)
    ];

  services = {
    home-manager.autoExpire = {
      enable = true;
      frequency = "Sat *-*-* 12:00:00"; # Run before Saturday evening nix.gc pass
      timestamp = "-7 days";
      store.cleanup = false; # System nix.gc sweeps expired HM roots in a single weekly pass
    };
    gpg-agent = {
      enable = true; # Keeps gpg key loaded
      pinentry.package = lib.mkDefault pkgs.pinentry-curses;
    };
  };

  programs = {
    git.enable = true; # MANDATORY
    direnv.enable = true; # Auto load nix shell when cd
    gpg.enable = true; # Useful cryptography tool
    jujutsu.enable = true; # Git compatible simpler VCS
    mergiraf.enable = true; # Smart Git merge tool
    rclone.enable = true; # Backup using cloud services
    delta.enable = true; # Better diff view (integrates with Git)
    # radicle.enable = true; # Decentralized code collaboration
    password-store.enable = true;
    mergiraf = {
      enableGitIntegration = true;
      enableJujutsuIntegration = true;
    };
    git = {
      package = lib.mkDefault pkgs.gitFull; # Includes git-credential-libsecret from binary cache
      lfs.enable = true;
      ignores = [
        "*.ignore"
        "*.ignore.*"
      ];
      settings = {
        user.email = config.user.email;
        user.name = config.user.description;
        init.defaultBranch = "main";
        fetch = {
          prune = true;
          pruneTags = true;
          fsckObjects = true;
        };
        pull.rebase = true;
        receive.fsckObjects = true;
        push.autoSetupRemote = true;
        push.followTags = true;
        transfer.fsckObjects = true;
        lfs.locksverify = true;
        diff = {
          algorithm = "histogram";
          colorMoved = "plain";
          mnemonicPrefix = true;
        };
        submodule = {
          recurse = true;
          fetchjobs = 8;
        };
        url."git@gitlab.com:gfauredev/".pushInsteadOf = "https://gitlab.com/gfauredev/";
        merge.conflictStyle = lib.mkForce "zdiff3";
      };
      settings.alias = {
        lg = "log --graph --abbrev-commit --decorate --format=format:'%C(bold blue)%h%C(reset) - %C(bold green)(%ar)%C(reset) %C(white)%s%C(reset) %C(dim white)- %an%C(reset)%C(bold yellow)%d%C(reset)' --all";
      };
    };
    delta = {
      enableGitIntegration = true;
      options.navigate = true;
    };
    jujutsu.settings.user = {
      name = config.user.description;
      email = config.user.email;
    };
    direnv.nix-direnv.enable = true;
    password-store.settings.PASSWORD_STORE_DIR = "${config.xdg.dataHome}/password-store";
  };
}
