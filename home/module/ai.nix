{
  config,
  pkgs-unstable,
  ...
}: # Local LLM inference, STT & Bubblewrap-sandboxed coding agents
let
  inherit (config.lib.sandbox) mkAgent;
  # Sandboxed coding agents (via mkAgent):
  # - Refuse launch unless $PWD is >= 2 levels under $HOME with NO hidden path component
  # - Shadow ALL hidden files and directories inside $PWD (read-only empty dir or /dev/null)
  # - Only expose $PWD + the agent's own state dirs (no ~/.ssh, ~/.gnupg, passwords, ~/.nix-flake)
  opencode-sandboxed = mkAgent {
    package = pkgs-unstable.opencode;
    stateDirs = [
      ''"$XDG_CONFIG_HOME/opencode"''
      ''"$XDG_DATA_HOME/opencode"''
      ''"$XDG_STATE_HOME/opencode"''
      ''"$XDG_CACHE_HOME/opencode"''
    ];
  };
  pi-sandboxed = mkAgent {
    package = pkgs-unstable.pi-coding-agent;
    stateDirs = [
      ''"$home_real/.pi"''
      ''"$XDG_CONFIG_HOME/pi"''
      ''"$XDG_CACHE_HOME/pi"''
    ];
  };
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
