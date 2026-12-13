{
  pkgs,
  pkgs-unstable,
  lib,
  ...
}: # Live ISO to install NixOS
let
  # NOTE: Live ISO intentionally shares pkgs-unstable.helix (via system/default.nix) and pkgs-unstable._7zz-rar (via lib/scripts.nix),
  # accepting a dual nixpkgs/unstablepkgs closure in exchange for parity with installed hosts.
  commonLib = import ../lib { inherit lib; };
  inherit (commonLib) swapfileInstructions;
  inherit (import ../lib/scripts.nix { inherit lib pkgs pkgs-unstable; })
    dateEdit
    extract
    usbMount
    timezone
    ;

  liveAliases = import ../home/module/shell/alias-set.nix {
    editor = "hx";
    pager = "${pkgs.ov}/bin/ov";
  };
  aliasesNu = lib.concatLines (
    lib.mapAttrsToList (k: v: "alias ${builtins.toJSON k} = ${v}") liveAliases
  );

  nuPlugins = with pkgs.nushellPlugins; [
    query
    gstat
    formats
  ];
  nuPluginRegistry = pkgs.runCommand "live-nushell-plugins" { } ''
    mkdir -p "$out"
    ${lib.getExe pkgs.nushell} \
      --plugin-config "$out/plugin.msgpackz" \
      --commands '${lib.concatStringsSep "; " (map (p: "plugin add ${lib.getExe p}") nuPlugins)}'
  '';

  zoxideNu = pkgs.runCommand "live-zoxide.nu" { } ''
    ${lib.getExe pkgs.zoxide} init nushell > "$out"
  '';

  brootNu = pkgs.runCommand "live-broot.nu" { } ''
    ${lib.getExe pkgs.broot} --print-shell-function nushell > "$out"
  '';

  liveNuConfig = pkgs.writeText "live-config.nu" ''
    $env.EDITOR = "hx"
    $env.PAGER = "${pkgs.ov}/bin/ov"
    $env.PROMPT_COMMAND_RIGHT = ""
    $env.SWAPFILE_INSTRUCTIONS = ${builtins.toJSON swapfileInstructions}
    $env.config.show_banner = false
    $env.config.rm.always_trash = true

    ${builtins.readFile ../home/module/shell/nushell/config.nu}

    source ${zoxideNu}
    source ${brootNu}

    ${aliasesNu}

    # Print NixOS setup steps and switch working directory to the embedded flake
    def --env cfg [] {
      nixos-install-helper
      cd /etc/nix-flake
    }
  '';

  installHelper = pkgs.writeShellApplication {
    name = "nixos-install-helper";
    runtimeInputs = [ pkgs.gawk ];
    text = ''
      awk '/^### _1\._/ { p = 1 } /^## / { p = 0 } p' ${../README.md}
    '';
  };

  # Fallback CLI `cfg` for non-Nushell sessions (Nushell's `def --env cfg` shadows this)
  cfgFallback = pkgs.writeShellApplication {
    name = "cfg";
    runtimeInputs = [ installHelper ];
    text = ''
      nixos-install-helper
      cd /etc/nix-flake || exit 1
      exec "${pkgs.nushell}/bin/nu"
    '';
  };
in
{
  networking.hostName = "LiveNixOS";
  imports = [ ./. ]; # Systems common defaults
  users.users = {
    root = {
      password = lib.mkOverride 50 "root"; # Local TTY rescue login; SSH password auth disabled below
      shell = lib.mkForce pkgs.nushell;
    };
    nixos = {
      isSystemUser = lib.mkForce false; # Normal user from installation-cd-minimal
      shell = lib.mkForce pkgs.nushell;
    };
  };
  # Match installation-cd-minimal passwordless sudo for autologged-in `nixos` (upstream only sets legacy security.sudo)
  security.sudo-rs.wheelNeedsPassword = false;
  systemd = {
    services.sshd.wantedBy = pkgs.lib.mkForce [ "multi-user.target" ];
    targets = {
      sleep.enable = false;
      suspend.enable = false;
      hibernate.enable = false;
      hybrid-sleep.enable = false;
    };
    # Wire shared Nushell + ov configs into both `nixos` and `root` home directories on the Live ISO
    tmpfiles.rules = [
      "d /home/nixos/.config 0755 nixos users -"
      "d /home/nixos/.config/nushell 0755 nixos users -"
      "L+ /home/nixos/.config/nushell/config.nu - - - - /etc/nushell/config.nu"
      "L+ /home/nixos/.config/nushell/plugin.msgpackz - - - - /etc/nushell/plugin.msgpackz"
      "d /home/nixos/.config/ov 0755 nixos users -"
      "L+ /home/nixos/.config/ov/config.yaml - - - - /etc/ov/config.yaml"
      "d /root/.config 0700 root root -"
      "d /root/.config/nushell 0700 root root -"
      "L+ /root/.config/nushell/config.nu - - - - /etc/nushell/config.nu"
      "L+ /root/.config/nushell/plugin.msgpackz - - - - /etc/nushell/plugin.msgpackz"
      "d /root/.config/ov 0700 root root -"
      "L+ /root/.config/ov/config.yaml - - - - /etc/ov/config.yaml"
    ];
  };
  networking.wireless.enable = lib.mkForce false; # Prefer NetworkManager
  boot.supportedFilesystems.zfs = lib.mkForce false; # Unused here (Btrfs), ZFS kernel module & tools weigh on the ISO size limit
  services = {
    openssh.enable = true; # Enable the OpenSSH daemon
    qemuGuest.enable = true; # To use inside VMs
    openssh.settings = {
      PermitRootLogin = lib.mkOverride 900 "prohibit-password"; # Override with "yes" only on trusted LAN
      PasswordAuthentication = lib.mkOverride 900 false; # Prefer root authorizedKeys in private flake
      KbdInteractiveAuthentication = lib.mkDefault false;
      PermitEmptyPasswords = lib.mkDefault false;
      X11Forwarding = lib.mkDefault false;
      AllowAgentForwarding = lib.mkDefault false;
    };
  };
  environment = {
    shells = with pkgs; [
      dash
      nushell
    ];
    variables = {
      EDITOR = "hx";
      PAGER = "${pkgs.ov}/bin/ov";
    };
    etc = {
      "nushell/config.nu".source = liveNuConfig;
      "nushell/plugin.msgpackz".source = "${nuPluginRegistry}/plugin.msgpackz";
      "ov/config.yaml".source = ../home/module/shell/ov.yaml;
    };
    # Consider making configure.sh able to install NixOS from live ISO, auto detect situation
    systemPackages =
      with pkgs;
      [
        installHelper
        cfgFallback
        dateEdit
        extract
        usbMount
        timezone
        nushell
        bat
        broot
        fastfetch
        fd
        jq
        nvme-cli
        ripgrep
        sbctl
        smartmontools
        trash-cli
        zoxide
      ]
      ++ nuPlugins;
  };
}
