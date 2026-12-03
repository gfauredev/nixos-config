{
  config,
  pkgs-unstable,
  ...
}: # Local LLM inference, STT & NixPak-sandboxed coding agents
let
  inherit (config.lib.sandbox) mkCli;
  # Sandboxed coding agents: only see $PWD + their own config/state dirs (no ~/.ssh, ~/.gnupg, passwords, or ~/.nix-flake)
  # TODO Block agents access to certain files/dirs: .git/, .env, .envrc…
  # TODO Refuse to start if current working directory is not under ~ plus at least one directory (~/projects/app ok, ~/projects not ok…)
  opencode-sandboxed = mkCli (
    { sloth, ... }:
    {
      app.package = pkgs-unstable.opencode;
      flatpak.appId = "ai.opencode.OpenCode";
      bubblewrap.bind.rw = [
        (sloth.mkdir (sloth.concat' sloth.xdgConfigHome "/opencode"))
        (sloth.mkdir (sloth.concat' sloth.xdgDataHome "/opencode"))
        (sloth.mkdir (sloth.concat' sloth.xdgStateHome "/opencode"))
        (sloth.mkdir (sloth.concat' sloth.xdgCacheHome "/opencode"))
      ];
    }
  );
  pi-sandboxed = mkCli (
    { sloth, ... }:
    {
      app.package = pkgs-unstable.pi-coding-agent;
      flatpak.appId = "dev.pi.CodingAgent";
      bubblewrap.bind.rw = [
        (sloth.mkdir (sloth.concat' sloth.homeDir "/.pi"))
        (sloth.mkdir (sloth.concat' sloth.xdgConfigHome "/pi"))
        (sloth.mkdir (sloth.concat' sloth.xdgCacheHome "/pi"))
      ];
    }
  );
in
{
  home.packages = [
    opencode-sandboxed # Sandboxed LLM coding agent CLI
    pi-sandboxed # Sandboxed coding agent CLI
    pkgs-unstable.llama-cpp
    pkgs-unstable.whisper-cpp # STT
    # pkgs-unstable.antigravity-cli # TODO Sandbox, allow unfree
    # pkgs-unstable.claude-code # TODO Sandbox, allow unfree
    # pkgs-unstable.codex # TODO Sandbox, allow unfree
  ];
}
