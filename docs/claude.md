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

## The chief = a persistent orchestrator Claude

`chief` is a long-lived detached Claude session you talk to (toggle with `c` in the office or
`<leader>gC`). It manages the Taskwarrior queue and spawns/monitors worker sessions. It uses
a built-in brief; override it with `chief.brief = "…"` or `chief.command = { … }`.

Because it runs in a detached tmux session, closing the float just *detaches* — the chief
keeps running and survives Neovim restarts.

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
