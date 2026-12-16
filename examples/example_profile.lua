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
  -- An action may carry a `prompt` template (placeholders: {description} {pr_ref} {ticket_ref}
  -- {project} {id}) to hand the agent guardrails, not just the description. Omit it for a default.
  actions = {
    o = {
      agent = "review",
      stage_tag = "reviewing",
      desc = "Spawn review",
      prompt = [[Review this office task from my LOCAL queue (uuid {id}).
Task: {description}
PR: {pr_ref}   Ticket: {ticket_ref}   Project: {project}

When done, do NOT close or merge anything automatically — STOP and ask me whether to
(1) mark the local task done (`task {id} done`), (2) close the ticket, or (3) both.]],
    },
    i = { agent = "implement", stage_tag = "implementing", desc = "Spawn implement" },
  },

  -- The chief: a persistent orchestrator Claude in a detached tmux session (toggle with `c`
  -- in the office, or <leader>gC). Uses the built-in brief unless you set brief/command.
  chief = { identity = "work" },

  -- Forced sync (`R` / :Office sync): commands run in parallel, each must exit when its source
  -- is up to date. The queue is refreshed afterwards and the added/removed tasks are reported.
  sync = {
    { name = "<puller>", command = { "systemctl", "--user", "start", "<puller>.service" } },
    { name = "<watcher>", command = { "<path-to-watcher-script>", "--sync" }, timeout = 300 },
  },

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
      -- A trigger is { match, on_match }. `create_task`/`stage_tag`/`annotate` are acted on by
      -- the plugin; any other on_match key is a free-form instruction the watcher Claude follows
      -- (bounded by allowed_tools). match.kind / match.condition are hints it interprets.
      triggers = {
        -- Create a queue draft for anything that needs action.
        {
          match = { kind = "actionable" },
          on_match = { create_task = true, stage_tag = "triage" },
        },
        -- Housekeeping every cycle: dedupe + close merged PRs.
        {
          match = { kind = "housekeeping" },
          on_match = {
            dedupe = "Before creating a task, `task export` and compare the PR/message link "
              .. "against existing tasks (pending AND completed); update the match instead.",
            close_merged = "For each pending task with a GitHub PR URL, `gh pr view <url> "
              .. "--json state -q .state`; if MERGED or CLOSED, run `task <uuid> done`.",
          },
        },
        -- A PR message with any emoji reaction = someone likely started it; flag do-not-merge.
        {
          match = { kind = "pull-request", condition = "the PR message has an emoji reaction" },
          on_match = {
            tag = "do-not-merge",
            note = "PR has a reaction (review likely started). If a task exists, tag it and say why.",
          },
        },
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
