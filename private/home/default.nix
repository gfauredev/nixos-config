# Example private Home Manager configuration (secrets, private accounts…)
_: {
  # Optional personal LTeX dictionaries stored in the private repo (change `_:` to `{ config, ... }:`, and
  # uncomment the matching ltex `dictionary` settings in home/module/editor/helix, which nothing reads yet)
  # xdg.configFile = {
  #   "ltex/fr.dict".source = config.lib.file.mkOutOfStoreSymlink "${config.location.private}/dict/fr";
  #   "ltex/en-GB.dict".source = config.lib.file.mkOutOfStoreSymlink "${config.location.private}/dict/en";
  #   "ltex/en-US.dict".source = config.lib.file.mkOutOfStoreSymlink "${config.location.private}/dict/en";
  # };

  # Radicle identity from secret/secret.yaml (decrypted with ~/.config/sops/age/key.txt into $XDG_RUNTIME_DIR, linked
  # as ~/.radicle/keys/radicle & radicle.pub; a key file already there is moved to *.pre-sops on the first switch).
  # Add it with `sops secret/secret.yaml`, from an existing identity (`cat ~/.radicle/keys/radicle{,.pub}`) or a new
  # one (`RAD_HOME=$(mktemp -d) rad auth --alias <alias>`, then the same files under that RAD_HOME):
  #   radicle:
  #     key: |
  #       -----BEGIN OPENSSH PRIVATE KEY-----
  #       …
  #       -----END OPENSSH PRIVATE KEY-----
  #     pub: ssh-ed25519 AAAA…
  # A key without passphrase (empty at `rad auth`) needs no unlocking, sops encrypts it at rest; with one, unlock it
  # per session with `rad auth` (ssh-agent) or set RAD_PASSPHRASE for the node
  # secrets.radicle.enable = true;

  # SSH keys provisioned via sops-nix + automatic pulling of the private config flake at ~/author/configureNix/private
  # during Home Manager activations (change `_:` above to `{ config, lib, ... }:`).
  #
  # Security model:
  # 1. Keep user SSH keys in a dedicated user-only SOPS file (e.g. `secret/user.yaml`), whose `.sops.yaml` creation
  #    rule encrypts ONLY to your user/admin age key (`~/.config/sops/age/key.txt`), NOT to host/server age keys
  #    (otherwise root on a compromised server could decrypt your personal SSH keys).
  # 2. Separate interactive and unattended keys:
  #    - Personal key (`~/.ssh/id_ed25519`, used for Git pushes, commit signing, servers): keep a passphrase on it
  #      (or prefer a hardware FIDO2 `ed25519-sk` key handle, unusable without the physical token).
  #    - Unattended pull key (`~/.ssh/id_ed25519_nix_private`): a dedicated passphrase-less key added as a READ-ONLY
  #      Deploy Key on the private config repo only, so home activations can clone/pull in BatchMode without exposing
  #      push, signing, or server access.
  #
  # Generate the read-only deploy key with `ssh-keygen -t ed25519 -N "" -C "nix-private-ro" -f /tmp/nix_private`,
  # add `/tmp/nix_private.pub` as a read-only Deploy Key on the private repository, store both keys in
  # `sops secret/user.yaml`, then shred/remove the temporary files:
  #   ssh:
  #     id_ed25519: |
  #       -----BEGIN OPENSSH PRIVATE KEY-----
  #       …
  #       -----END OPENSSH PRIVATE KEY-----
  #     id_ed25519_pub: ssh-ed25519 AAAA…
  #     nix_private: |
  #       -----BEGIN OPENSSH PRIVATE KEY-----
  #       …
  #       -----END OPENSSH PRIVATE KEY-----
  #     nix_private_pub: ssh-ed25519 AAAA…
  #
  # On a fresh install, `home-manager-first-activation` runs before `~/.config/sops/age/key.txt` exists, so the
  # private repo pull skips cleanly; once `~/.config/sops/age/key.txt` is placed and home activation runs (e.g.
  # `home-manager switch --flake /etc/nix-flake#USER@HOST`), sops-nix decrypts the keys into $XDG_RUNTIME_DIR
  # (tmpfs, mode 0400) and `pullConfigFlakes` clones `~/author/configureNix/private` automatically.
  #
  # sops.secrets = {
  #   "ssh/id_ed25519" = {
  #     sopsFile = ../secret/user.yaml;
  #     path = "${config.home.homeDirectory}/.ssh/id_ed25519";
  #     mode = "0400";
  #   };
  #   "ssh/id_ed25519_pub" = {
  #     sopsFile = ../secret/user.yaml;
  #     path = "${config.home.homeDirectory}/.ssh/id_ed25519.pub";
  #     mode = "0644";
  #   };
  #   "ssh/nix_private" = {
  #     sopsFile = ../secret/user.yaml;
  #     path = "${config.home.homeDirectory}/.ssh/id_ed25519_nix_private";
  #     mode = "0400";
  #   };
  #   "ssh/nix_private_pub" = {
  #     sopsFile = ../secret/user.yaml;
  #     path = "${config.home.homeDirectory}/.ssh/id_ed25519_nix_private.pub";
  #     mode = "0644";
  #   };
  # };
  #
  # Keep any pre-existing non-symlink SSH key files aside before sops-nix replaces them with symlinks
  # home.activation.sshKeysPreSops = lib.hm.dag.entryBetween [ "sops-nix" ] [ "writeBoundary" ] ''
  #   for key in \
  #     ${lib.escapeShellArg "${config.home.homeDirectory}/.ssh/id_ed25519"} \
  #     ${lib.escapeShellArg "${config.home.homeDirectory}/.ssh/id_ed25519.pub"} \
  #     ${lib.escapeShellArg "${config.home.homeDirectory}/.ssh/id_ed25519_nix_private"} \
  #     ${lib.escapeShellArg "${config.home.homeDirectory}/.ssh/id_ed25519_nix_private.pub"}; do
  #     if [ -f "$key" ] && [ ! -L "$key" ] && [ ! -e "$key.pre-sops" ]; then
  #       verboseEcho "Moving $key to $key.pre-sops (now provisioned by sops-nix)"
  #       run mv "$key" "$key.pre-sops"
  #     fi
  #   done
  # '';
  #
  # Pin the forge's SSH host key declaratively (verify against the forge's published fingerprints, e.g.
  # `ssh-keyscan -t ed25519 github.com`) so unattended BatchMode=yes pulls verify the server on fresh hosts
  # without falling back to TOFU (`StrictHostKeyChecking=accept-new`). You can also pin it system-wide via
  # NixOS `programs.ssh.knownHosts` instead of `UserKnownHostsFile` below.
  # xdg.configFile."ssh/known_hosts_forges".text = ''
  #   github.com ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAA…
  # '';
  #
  # Route the dedicated alias through the read-only deploy key while keeping `github.com` on your personal key
  # programs.ssh = {
  #   enable = true;
  #   enableDefaultConfig = false;
  #   matchBlocks = {
  #     "github-nix-private" = {
  #       hostname = "github.com";
  #       user = "git";
  #       identityFile = "${config.home.homeDirectory}/.ssh/id_ed25519_nix_private";
  #       identitiesOnly = true;
  #       extraOptions.UserKnownHostsFile = "${config.xdg.configHome}/ssh/known_hosts_forges";
  #     };
  #   };
  # };
  #
  # Pull/fetch unattended via the read-only deploy key; `git push` / `cfg p` rewrites to `github.com` (personal key)
  # location.remote.private = "git@github-nix-private:YOUR_USER/nixos-config-private.git";
  # programs.git.settings.url."git@github.com:YOUR_USER/nixos-config-private.git".pushInsteadOf =
  #   "git@github-nix-private:YOUR_USER/nixos-config-private.git";
}
