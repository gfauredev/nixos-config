{
  config,
  lib,
  pkgs-unstable, # AI evolves FAST
  ...
}: # Local LLM inference, STT & Bubblewrap-sandboxed coding agents
let
  inherit (config.lib.sandbox) mkAgent;
  # Sandboxed coding agents (via mkAgent):
  # - Refuse launch unless $PWD is >= 2 levels under $HOME with NO hidden path component
  # - Mount .git read-only with hooks & config shadowed; shadow all other hidden files/dirs/sockets
  # - Reach only their API, code forges & package registries (sandbox.agentAllow), through an allowlisting HTTPS
  #   egress proxy (no direct internet, LAN, host or DNS); more host names, host ports & IP[:PORT]s per project with
  #   sandbox.agentProjects."<dir relative to ~>".allow, or per launch with AGENT_ALLOW="docs.rs,5432,192.168.1.2:443"
  # - API keys set on the host (ANTHROPIC_API_KEY, OPENAI_API_KEY) are added by the proxy, never seen by the agent
  # - Their servers on ports 8000-8999 are reachable on the host loopback while listening (AGENT_EXPOSE_PORTS)
  # - Can't create user namespaces, but for Codex: AGENT_USERNS=1 lets them (tests in a sandboxed Chromium…)
  # - Run in a systemd scope with memory, task & CPU limits (sandbox.agentLimits, AGENT_LIMITS)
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
  # Read-only configuration (mkAgent readOnlyPaths): hooks, MCP servers, plugins, extensions & instructions an
  # injected session could otherwise plant for every later one; edit them outside the sandbox, or launch once with
  # AGENT_WRITABLE_CONFIG=1 to let the agent save them (plugin install, /model default…)
  roFiles =
    base: files:
    map (path: {
      inherit base path;
      defaultContent = if lib.hasSuffix ".json" path || lib.hasSuffix ".jsonc" path then "{}\n" else "";
    }) files;
  roDirs =
    base: dirs:
    map (path: {
      inherit base path;
      dir = true;
    }) dirs;
  # Model providers of multi-provider agents (trim to the ones used)
  providerHosts = [
    "*.anthropic.com"
    "claude.ai"
    "api.openai.com"
    "auth.openai.com"
    "chatgpt.com"
    "generativelanguage.googleapis.com"
    "oauth2.googleapis.com"
    "accounts.google.com"
    "openrouter.ai"
    "api.mistral.ai"
    "api.githubcopilot.com"
  ];
  opencode-sandboxed = mkAgent {
    package = pkgs-unstable.opencode;
    allow = providerHosts ++ [
      "opencode.ai"
      "*.opencode.ai"
      "models.dev" # Model catalogue
    ];
    readOnlyPaths =
      roFiles "xdgConfig" [
        "opencode/config.json" # Merged with the two others
        "opencode/opencode.json"
        "opencode/opencode.jsonc"
        "opencode/AGENTS.md"
      ]
      ++ roDirs "xdgConfig" (
        lib.concatMap
          (d: [
            "opencode/${d}"
            "opencode/${d}s"
          ])
          [
            "agent"
            "command"
            "mode"
            "plugin"
            "skill"
            "tool"
          ]
      );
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
    allow = providerHosts;
    readOnlyPaths =
      roFiles "home" [
        ".pi/agent/settings.json" # Also lists packages (extensions) to install
        ".pi/agent/AGENTS.md"
        ".pi/agent/SYSTEM.md" # Replaces the system prompt, ignored while empty
        ".pi/agent/APPEND_SYSTEM.md"
      ]
      ++ [
        {
          base = "home";
          path = ".pi/agent/models.json"; # Provider URLs, API key commands
          defaultContent = "{\"providers\":{}}\n"; # Required key
        }
      ]
      ++ roDirs "home" [
        ".pi/agent/AGENTS.override.md" # Read instead of AGENTS.md, even empty, but skipped when a directory
        ".pi/agent/extensions"
        ".pi/agent/skills"
        ".pi/agent/prompts"
      ];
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
    readOnlyPaths =
      roFiles "home" [
        ".gemini/settings.json" # mcpServers, tool discovery commands…
        ".gemini/GEMINI.md"
        ".gemini/AGENTS.md"
        ".gemini/config/GEMINI.md"
        ".gemini/config/AGENTS.md"
        ".gemini/config/hooks.json"
        ".gemini/config/mcp_config.json"
      ]
      ++ roDirs "home" [
        ".gemini/commands"
        ".gemini/extensions"
        ".gemini/config/agents"
        ".gemini/config/global_workflows"
        ".gemini/config/plugins"
        ".gemini/config/rules"
        ".gemini/config/sidecars"
        ".gemini/config/skills"
        ".gemini/config/workflows"
      ];
    allow = [
      "*.googleapis.com"
      "accounts.google.com"
      "antigravity.google"
      "*.antigravity.google"
    ];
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
    # ~/.claude.json stays writable (Claude Code keeps its state there), its mcpServers included
    readOnlyPaths =
      roFiles "home" [
        ".claude/settings.json" # hooks, statusLine & apiKeyHelper commands, permissions, env
        ".claude/CLAUDE.md"
      ]
      ++ roDirs "home" [
        ".claude/hooks"
        ".claude/commands"
        ".claude/agents"
        ".claude/skills"
        ".claude/plugins"
        ".claude/output-styles"
        ".claude/rules" # Instructions, like CLAUDE.md
        ".claude/workflows"
      ];
    allow = [
      "*.anthropic.com"
      "claude.ai"
      "*.claude.ai"
      "*.claude.com"
    ];
    credentials = [
      {
        key = "ANTHROPIC_API_KEY";
        baseUrl = "ANTHROPIC_BASE_URL";
        upstream = "https://api.anthropic.com";
        header = "x-api-key";
      }
    ];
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
    userNamespaces = true; # Its own sandbox, around each command, is bwrap too and fails without
    # config.toml: MCP servers, notify command, sandbox & approval policies, trusted projects (trust them outside)
    readOnlyPaths =
      roFiles "home" [
        ".codex/config.toml"
        ".codex/AGENTS.md"
        ".codex/AGENTS.override.md" # Read instead of AGENTS.md unless empty
        ".codex/hooks.json"
      ]
      ++ roDirs "home" [
        ".codex/agents"
        ".codex/prompts"
        ".codex/rules"
        ".codex/skills"
      ];
    allow = [
      "*.openai.com"
      "chatgpt.com"
      "*.chatgpt.com"
    ];
    credentials = [
      {
        key = "OPENAI_API_KEY";
        baseUrl = "OPENAI_BASE_URL";
        upstream = "https://api.openai.com/v1";
        header = "Authorization";
        prefix = "Bearer ";
      }
    ];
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
