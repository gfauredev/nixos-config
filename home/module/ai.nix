{
  config,
  pkgs-unstable,
  ...
}: # Local LLM inference, STT & Bubblewrap-sandboxed coding agents
let
  inherit (config.lib.sandbox) mkAgent;
  # Sandboxed coding agents (via mkAgent):
  # - Refuse launch unless $PWD is >= 2 levels under $HOME with NO hidden path component
  # - Mount .git read-only with hooks & config shadowed; shadow all other hidden files/dirs/sockets
  # - Block host localhost and all LAN/RFC1918/link-local egress by default (opt-in via AGENT_ALLOW_PORTS / AGENT_ALLOW_LAN)
  # - Only expose $PWD + the agent's own state dirs (no ~/.ssh, ~/.gnupg, passwords, ~/.nix-flake)
  opencode-sandboxed = mkAgent {
    package = pkgs-unstable.opencode;
    stateDirs = [
      {
        base = "xdgConfig";
        path = "opencode";
      }
      {
        base = "xdgData";
        path = "opencode";
      }
      {
        base = "xdgState";
        path = "opencode";
      }
      {
        base = "xdgCache";
        path = "opencode";
      }
    ];
  };
  pi-sandboxed = mkAgent {
    package = pkgs-unstable.pi-coding-agent;
    stateDirs = [
      {
        base = "home";
        path = ".pi";
      }
      {
        base = "xdgConfig";
        path = "pi";
      }
      {
        base = "xdgCache";
        path = "pi";
      }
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
