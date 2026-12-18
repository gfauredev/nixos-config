{
  config,
  pkgs-unstable, # AI evolves FAST
  ...
}: # Local LLM inference, STT & Bubblewrap-sandboxed coding agents
let
  inherit (config.lib.sandbox) mkAgent;
  # Sandboxed coding agents (via mkAgent):
  # - Refuse launch unless $PWD is >= 2 levels under $HOME with NO hidden path component
  # - Mount .git read-only with hooks & config shadowed; shadow all other hidden files/dirs/sockets
  # - Block host localhost and all LAN/RFC1918/link-local egress by default; opt-in host ports & LAN IP[:PORT]s per
  #   project with sandbox.agentProjects."<dir relative to ~>".allow, or per launch with AGENT_ALLOW="5432,192.168.1.2:443"
  # - Except development ports 8000-8999, forwarded both ways while a server listens there (AGENT_DEV_PORTS)
  # - Only expose $PWD + the agent's own state dirs (no ~/.ssh, ~/.gnupg, passwords, ~/.nix-flake)
  # Vicinae runs ACP agents (and opens their sessions) in its empty scratch dir $XDG_CACHE_HOME/vicinae/ai-cli,
  # hidden so refused by default: allowed exactly for the agents it drives. Their vicinae-mcp tools reach Vicinae
  # only through the allowlisting proxy (launcher/vicinae), bound where vicinae-mcp expects the raw socket
  vicinaeAcpDir = {
    base = "xdgCache";
    path = "vicinae/ai-cli";
    sockets = [
      {
        source = "vicinae-agent/vicinae.sock";
        target = "vicinae/vicinae.sock";
      }
    ];
  };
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
  antigravity-sandboxed = mkAgent {
    package = pkgs-unstable.antigravity-cli;
    workDirs = [ vicinaeAcpDir ]; # agy acp
    stateDirs = [
      {
        base = "home";
        path = ".gemini";
      }
      {
        base = "xdgConfig";
        path = "Antigravity";
      }
      {
        base = "xdgConfig";
        path = "antigravity";
      }
      {
        base = "xdgData";
        path = "antigravity";
      }
      {
        base = "xdgState";
        path = "antigravity";
      }
      {
        base = "xdgCache";
        path = "antigravity";
      }
    ];
    allowedEnvVars = [
      "ANTIGRAVITY_API_KEY"
      "GEMINI_API_KEY"
      "GOOGLE_API_KEY"
      "GOOGLE_CLOUD_LOCATION"
      "GOOGLE_CLOUD_PROJECT"
    ];
  };
  claudeState = {
    stateDirs = [
      {
        base = "home";
        path = ".claude";
      }
      {
        base = "xdgConfig";
        path = "claude";
      }
      {
        base = "xdgData";
        path = "claude";
      }
      {
        base = "xdgState";
        path = "claude";
      }
      {
        base = "xdgCache";
        path = "claude";
      }
    ];
    stateFiles = [
      {
        base = "home";
        path = ".claude.json";
        defaultContent = "{}\n";
      }
    ];
    allowedEnvVars = [
      "ANTHROPIC_API_KEY"
      "ANTHROPIC_BASE_URL"
      "ANTHROPIC_MODEL"
      "CLAUDE_CODE_USE_BEDROCK"
      "CLAUDE_CODE_USE_VERTEX"
      "CLAUDE_CONFIG_DIR"
    ];
  };
  claude-sandboxed = mkAgent (claudeState // { package = pkgs-unstable.claude-code; });
  # Claude Code over ACP for Vicinae, found on PATH so it never falls back to an unsandboxed `npx` download
  claude-agent-acp-sandboxed = mkAgent (
    claudeState
    // {
      package = pkgs-unstable.claude-agent-acp; # Runs the claude-code it was built with, sharing its state
      workDirs = [ vicinaeAcpDir ];
    }
  );
  codex-sandboxed = mkAgent {
    package = pkgs-unstable.codex;
    stateDirs = [
      {
        base = "home";
        path = ".codex";
      }
      {
        base = "xdgConfig";
        path = "codex";
      }
      {
        base = "xdgData";
        path = "codex";
      }
      {
        base = "xdgState";
        path = "codex";
      }
      {
        base = "xdgCache";
        path = "codex";
      }
    ];
    allowedEnvVars = [
      "AZURE_OPENAI_API_KEY"
      "CODEX_API_KEY"
      "CODEX_HOME"
      "OPENAI_API_KEY"
    ];
  };
in
{
  home.packages = [
    opencode-sandboxed # Sandboxed LLM coding agent CLI
    pi-sandboxed # Sandboxed coding agent CLI
    antigravity-sandboxed # Sandboxed Antigravity coding agent CLI
    claude-sandboxed # Sandboxed Claude Code coding agent CLI
    claude-agent-acp-sandboxed # Sandboxed Claude Code ACP adapter (Vicinae AI)
    codex-sandboxed # Sandboxed OpenAI Codex coding agent CLI
    # llama-cpp
    # whisper-cpp # STT
  ];
}
