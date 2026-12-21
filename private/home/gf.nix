# Example per-user private Home Manager configuration for `gf`
# Loaded ONLY for user `gf` by private/flake.nix (never shared with other users), alongside the per-user SOPS file
# `secret/user/gf.yaml`. In `.sops.yaml`, encrypt each `secret/user/<user>.yaml` ONLY to that user's own age key
# (`~<user>/.config/sops/age/key.txt`) — never to host/server age keys nor to other users' age keys:
#   creation_rules:
#     - path_regex: ^secret/user/gf\.yaml$
#       age: <gf-age-public-key>
#     - path_regex: ^secret/secret\.yaml$
#       age: <host1-age-pubkey>,<host2-age-pubkey>,<admin-age-pubkey>
_: {
  # Radicle identity from secret/user/gf.yaml (decrypted with ~/.config/sops/age/key.txt into $XDG_RUNTIME_DIR,
  # linked as ~/.radicle/keys/radicle & radicle.pub; a key file already there is moved to *.pre-sops on first switch).
  # Add it with `sops secret/user/gf.yaml`, from an existing identity (`cat ~/.radicle/keys/radicle{,.pub}`) or a new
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

  # SSH key provisioned via sops-nix + automatic pulling of the private config flake at ~/author/configureNix/private
  # during Home Manager activations (change `_:` above to `{ config, lib, ... }:`).
  #
  # Add this user's keypair to `sops secret/user/gf.yaml` (encrypted at rest by sops and LUKS2 FDE; decrypted only
  # into $XDG_RUNTIME_DIR tmpfs with mode 0400). A passphrase-less key lets home activations clone/pull unattended in
  # BatchMode; if the key has a passphrase, interactive `ssh-agent` works as usual and unattended pulls simply skip.
  #   ssh:
  #     id_ed25519: |
  #       -----BEGIN OPENSSH PRIVATE KEY-----
  #       …
  #       -----END OPENSSH PRIVATE KEY-----
  #     id_ed25519_pub: ssh-ed25519 AAAA…
  #
  # On a fresh install, `home-manager-first-activation` runs before `~/.config/sops/age/key.txt` exists, so the
  # private repo pull skips cleanly; once `~/.config/sops/age/key.txt` is placed and home activation runs (e.g.
  # `home-manager switch --flake /etc/nix-flake#gf@HOST`), sops-nix links `~/.ssh/id_ed25519{,.pub}` and
  # `pullConfigFlakes` clones `~/author/configureNix/private` automatically.
  #
  # sops.secrets = {
  #   "ssh/id_ed25519" = {
  #     path = "${config.home.homeDirectory}/.ssh/id_ed25519";
  #     mode = "0400";
  #   };
  #   "ssh/id_ed25519_pub" = {
  #     path = "${config.home.homeDirectory}/.ssh/id_ed25519.pub";
  #     mode = "0644";
  #   };
  # };
  #
  # Keep any pre-existing non-symlink SSH key files aside before sops-nix replaces them with symlinks
  # home.activation.sshKeysPreSops = lib.hm.dag.entryBetween [ "sops-nix" ] [ "writeBoundary" ] ''
  #   for key in \
  #     ${lib.escapeShellArg "${config.home.homeDirectory}/.ssh/id_ed25519"} \
  #     ${lib.escapeShellArg "${config.home.homeDirectory}/.ssh/id_ed25519.pub"}; do
  #     if [ -f "$key" ] && [ ! -L "$key" ] && [ ! -e "$key.pre-sops" ]; then
  #       verboseEcho "Moving $key to $key.pre-sops (now provisioned by sops-nix)"
  #       run mv "$key" "$key.pre-sops"
  #     fi
  #   done
  # '';
  #
  # Pin the forge's SSH host key declaratively (verify against the forge's published fingerprints, e.g.
  # `ssh-keyscan -t ed25519 github.com`) so unattended BatchMode=yes pulls verify the server on fresh hosts
  # without falling back to TOFU (`StrictHostKeyChecking=accept-new`). Alternatively pin it system-wide via
  # NixOS `programs.ssh.knownHosts`.
  # xdg.configFile."ssh/known_hosts_forges".text = ''
  #   github.com ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAA…
  # '';
  # programs.ssh = {
  #   enable = true;
  #   enableDefaultConfig = false;
  #   matchBlocks."github.com" = {
  #     user = "git";
  #     identityFile = "${config.home.homeDirectory}/.ssh/id_ed25519";
  #     identitiesOnly = true;
  #     extraOptions.UserKnownHostsFile = "${config.xdg.configHome}/ssh/known_hosts_forges";
  #   };
  # };
  #
  # Automatically clone/fast-forward the private config flake at ~/author/configureNix/private on home activations
  # location.remote.private = "git@github.com:YOUR_USER/nixos-config-private.git";
}
