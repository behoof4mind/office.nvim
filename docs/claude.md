# Using office.nvim with Claude

office.nvim is **domain-agnostic** — it orchestrates *your* Claude agents over *your* task
queue. It ships no company, repo, channel, or agent names; everything comes from the office
profile you write. This page explains how the pieces map onto Claude so you can wire it to
your own setup.

## Prerequisites

- **Claude Code CLI** — the `claude` command on your `PATH`.
- **tmux** (required for the chief and the default worker host) and/or **wezterm**.
- **Taskwarrior** (`task`) — the shipped queue backend.
- Optional: `nvim-web-devicons` for glyphs; MCP servers for watchers.

## What you actually need to configure

The plugin ships **no** defaults for any of this — you supply it in your profile. Minimum to be
useful is the first three; the rest is optional.

| Key | Need it? | What to put there |
|-----|----------|-------------------|
| `queue` | **required** | `adapter = "taskwarrior"` + a `filter` (e.g. `status:pending`). |
| `agents` | **required** | One Claude invocation per role. Start with two: a **reviewer** (`claude --agent <your-reviewer>`) and an **implementer** (plain `claude`). Add more roles (security / scope / compat) to form a review *team*. |
| `actions` | **required** | The hotkeys that launch agents (e.g. `o` → review, `i` → implement) + the `stage_tag` each sets. Optionally a `prompt` template (see below). |
| `chief` | recommended | Just `{ identity = "..." }` — the built-in brief works. |
| `watchers` | optional | Background agents that fill the queue from sources (Slack, …). |
| `integrations` | optional | `tracker` (lazy-jira) + `github.org` — enables the `t`/`p` link keys. |
| `paths` | optional | Where your briefs / epics / drafts live. |
| `ui` | optional | Panes, sizes, icons, border, highlights. Omit for clean defaults. |

**Finding your agents:** `ls ~/.claude/agents/` (plus any project `.claude/agents/` and plugin
agents). Each file's name is what you pass to `claude --agent <name>`. Verify one runs:
`claude --agent <name> "hello"`. No custom agents yet? Use plain `claude` for everything and
pick skills/subagents inside the session.

## Agents = Claude invocations

Each entry under `agents` in your profile is just a way to launch Claude, wrapped in a login
shell so it inherits your `PATH`:

```lua
agents = {
  review = {
    command = { "fish", "-l", "-i", "-c", "claude --agent my-reviewer {prompt}" },
    host = "tmux", identity = "work",
  },
}
```

- `--agent my-reviewer` must name an agent that **exists in your Claude setup**
  (`~/.claude/agents/*.md`, a project `.claude/agents/`, or a plugin). Omit `--agent` for a
  plain interactive session.
- `{prompt}` is replaced by the task's context (description + PR/ticket refs), so the agent
  starts working *on the task* instead of a blank session.
- `identity` is a **label only** — the plugin never stores a credential; Claude resolves auth
  from your environment.

An "action" binds a hotkey to an agent and the tag it sets:

```lua
actions = { o = { agent = "review", stage_tag = "reviewing" } },
```

Pressing `o` on a task spawns `office_<taskid>_review` (a detached tmux session) running your
reviewer with the task prompt. A **team** is just several roles on one task
(`office_<taskid>_security`, `_scope`, …) — the cockpit discovers and shows them all.

### Task context: the `{prompt}` placeholder

Two layers substitute task fields, so the agent opens already working *on the task*:

- In `agent.command`, these placeholders are filled from the focused task:
  `{prompt}` · `{description}` · `{pr_ref}` · `{ticket_ref}` · `{project}` · `{id}`.
  `{prompt}` is the composed task context (default, or your action template below).
- An action may carry its own **`prompt` template** using the same placeholders — this becomes
  `{prompt}`. Use it to hand the agent guardrails, not just the description:

```lua
actions = {
  o = {
    agent = "review", stage_tag = "reviewing", desc = "Spawn review",
    prompt = [[Review this office task from my LOCAL queue (uuid {id}).
Task: {description}
PR: {pr_ref}   Ticket: {ticket_ref}   Project: {project}

When done, do NOT close or merge anything automatically — STOP and ask me whether to
(1) mark the local task done (`task {id} done`), (2) close the ticket, or (3) both.]],
  },
}
```

A whole-element placeholder (`"{prompt}"` as its own argv word) is passed raw; embedded in a
larger `-c` string it is shell-quoted for you. Omit `prompt` and you get a sensible default
("Work on this office task: …"). `{id}` is the Taskwarrior uuid — handy for the closing step.

## The chief = a persistent orchestrator Claude

`chief` is a long-lived detached Claude session you **talk to**. It manages the Taskwarrior
queue and spawns/monitors worker sessions on your behalf.

**Configure it** — the built-in brief is enough to start:

```lua
chief = { identity = "work" }          -- or: { brief = "…" } / { command = { … } }
```

**Spawn / open it.** There is no separate "start" step — opening the float creates the chief's
detached tmux session (`office_chief`) on first use and attaches to it:

- `c` while the office tab is focused, or
- `<leader>gC` from anywhere, or
- `:Office chief`.

**Talk to it** like any interactive Claude Code session — type in the float. Useful asks:

- "Read `task export` and triage the queue — tag anything that needs me `+needs-action`."
- "Spawn a review team (security, scope, compat) on task `<uuid>`."
- "What's blocked, and why?"  ·  "Add a task to review PR 123 with high priority."

It follows the same **draft-only** rule: it prepares drafts and spawns sessions, never sends,
posts, or merges. When it needs a decision it tags the task and the cockpit surfaces it.

**Hide / detach / keys** (inside the float): `<C-q>` (or `q` in normal mode) closes the float —
this only *detaches*; the chief keeps running. `z` / `<C-w>z` zoom, `<C-o>` or the mouse wheel
scroll back. Because the session is detached in tmux, it **survives Neovim restarts** — reopen
and you re-attach to the same conversation. The command bar shows a live **chief status**
(`○ idle` / `◐ working` / `⚑ needs you`) so you know when it wants you without opening the float.

## Watchers = scoped, self-looping `claude -p`

A `watcher` monitors sources (e.g. a Slack channel) on a cadence and creates tasks:

```lua
watchers = {
  slack = {
    host = "tmux", identity = "work", cadence = "10m",
    sources = { { kind = "slack", channel = "#your-channel" } },
    triggers = { { match = { kind = "actionable" }, on_match = { create_task = true } } },
    allowed_tools = { "<your-slack-mcp-read-tool>", "Bash" },
    autostart = true,
  },
}
```

The plugin launches a detached loop: `while true; claude -p --allowedTools <tools>
--append-system-prompt-file <brief>; sleep <cadence>; end`. So:

- The watcher is **scoped** — it may only use the `allowed_tools` you list (passed to Claude
  via `--allowedTools`, which Claude enforces). Include `Bash` so it can run `task add`.
- Its MCP must be available to the **CLI** — check with `claude mcp list`. A connector that
  only works in the claude.ai app won't be visible to `claude -p`.
- It is **draft-only**: it creates/updates queue tasks, never replies or posts back.

### Writing triggers

`sources`, `cadence`, and `triggers` are JSON-encoded into the watcher's brief — so a trigger is
really a **natural-language instruction the watcher Claude reads**, not a fixed DSL. A trigger is
`{ match = {…}, on_match = {…} }`:

- `match` describes *which* messages to act on — e.g. `kind = "actionable"` / `"pull-request"` /
  `"housekeeping"`, plus a free-form `condition` string (`"the PR message has an emoji reaction"`).
  These are hints the watcher interprets; invent whatever kinds fit your sources.
- `on_match` says *what to do*. Three keys the plugin itself acts on when it applies a match:
  `create_task = true`, `stage_tag = "<tag>"`, `annotate = "<note>"`. **Any other key is a
  free-form instruction** to the watcher — e.g. `dedupe`, `close_merged`, `tag`, `note`,
  `skip_if_assigned_elsewhere`. Example: a housekeeping trigger whose `on_match.close_merged`
  tells it "for each task with a PR URL, `gh pr view --json state`; if MERGED, `task <uuid> done`."

Keep `on_match` instructions explicit — the watcher does exactly what the text says, bounded by
`allowed_tools`. See `examples/example_profile.lua` for a multi-trigger watcher.

## Safety: draft-only

The plugin, the chief, and watchers never send, post, reply, or merge to any external system.
They open drafts and spawn sessions; a human acts on anything outward. This is enforced by a
test (`tests/safety_spec.lua`) that fails if any outward call appears in the plugin source.

## Hosts

- **tmux** — the reference host. Detached sessions survive the editor; the chief embeds a
  tmux attach in a Neovim float.
- **wezterm** — second host; `w` pops a session into a real wezterm tab.

Workers survive Neovim closing. (wezterm panes also die if you close wezterm; tmux survives
both.)
