-- EXAMPLE office profile — NEVER auto-loaded (the plugin is domain-agnostic).
-- Copy it somewhere on your Lua path, change the placeholders to YOUR setup, and:
--     require("office").setup(require("my_office_profile"))
--
-- Nothing here is a plugin default. Every value is yours to change. Replace every
-- <PLACEHOLDER> with your own org / channels / agent names.

return {
  -- Where the work queue comes from. Taskwarrior is the shipped adapter.
  queue = {
    adapter = "taskwarrior",
    opts = { filter = "status:pending" },
  },

  -- Named agents. Each is a Claude invocation; `identity` is a LABEL only — the plugin never
  -- holds a credential, the host/agent (your machine's Claude) resolves it. The command is
  -- wrapped in a login shell so it inherits your full PATH (where `claude` lives).
  agents = {
    review = {
      command = { "fish", "-l", "-i", "-c", "claude --agent <your-review-agent> {prompt}" },
      host = "tmux",
      identity = "work",
    },
    implement = {
      command = { "fish", "-l", "-i", "-c", "claude {prompt}" },
      host = "tmux",
      identity = "work",
    },
  },

  -- Per-row action hotkeys on the queue list. `{prompt}` is replaced with the task context.
  actions = {
    o = { agent = "review", stage_tag = "reviewing", desc = "Spawn review" },
    i = { agent = "implement", stage_tag = "implementing", desc = "Spawn implement" },
  },

  -- The chief: a persistent orchestrator Claude in a detached tmux session (toggle with `c`
  -- in the office, or <leader>gC). Uses the built-in brief unless you set brief/command.
  chief = { identity = "work" },

  -- Background watchers: detached, self-looping, scoped by allowed_tools. Draft-only.
  -- The plugin auto-builds a self-looping `claude -p` when `command` is omitted.
  watchers = {
    slack = {
      host = "tmux",
      identity = "work",
      cadence = "10m",
      sources = {
        { kind = "slack", channel = "#<your-channel>" },
      },
      triggers = {
        { match = { kind = "actionable" }, on_match = { create_task = true, stage_tag = "triage" } },
      },
      -- The watcher may ONLY use these tools (passed to Claude via --allowedTools).
      allowed_tools = { "<your-slack-mcp-read-tool>", "Bash" },
      autostart = false,
    },
  },

  integrations = {
    tracker = { provider = "lazy-jira", site = "<your-org>.atlassian.net", project = "<PROJ>" },
    github = { org = "<your-github-org>" },
  },

  paths = {
    briefs = "~/office/briefs",
    epics = "~/office/epics",
    drafts = "~/office/drafts",
  },

  -- Appearance (all optional). Omit `ui` entirely for the clean defaults.
  ui = {
    panes = { "list", "board", "sessions" },
    sizes = { list = 0.5, board = 0.5, sessions = 8 },
    icons = true,
    border = "rounded",
    highlights = { OfficeInFlight = "DiagnosticWarn", OfficeStale = "Comment" },
    finder = { include_artifact_bodies = true },
    -- terminal_spawn = { "wezterm", "cli", "spawn", "--" }, -- for `w` (pop to a terminal tab)
  },

  -- Override office-level hotkeys here if you like, e.g. keymaps = { filter = "/" }.
}
