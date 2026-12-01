---
description: Install and configure office.nvim — a Neovim cockpit for a personal office of Claude agents.
---

You are helping me install and start using **office.nvim**, a Neovim plugin, with my own
Claude Code setup. Be interactive: check what I have, ask about what you don't know, and
confirm before editing any of my config files.

## What office.nvim is (what we want to achieve)

A domain-agnostic Neovim (LazyVim) cockpit for running a personal "office" of Claude Code
agents over a task queue, without leaving the editor:

- One tab shows the prioritized **queue**, a **task board**, and **live agent sessions**.
- Launch **review / implement agents** on a task with one key; they run **detached**
  (tmux / wezterm) and keep running if the editor closes.
- A **chief** — a persistent Claude session I talk to that manages tasks and spawns worker
  teams (e.g. three reviewer roles on one PR).
- **Watchers** — background Claude that feed the queue from sources (e.g. Slack channels),
  looping on a cadence, scoped by an MCP allowlist (only the tools I list).
- **Draft-only**: it opens drafts and spawns sessions but never sends, posts, or merges.
  Nothing company-specific is baked in — every specific comes from my profile.

Repo: https://github.com/behoof4mind/office.nvim
Claude integration guide: `docs/claude.md` in that repo (read it for how each piece maps onto Claude).

## Your task — walk me through it

**1. Prerequisites** — check each, help install anything missing:
- Neovim ≥ 0.10, `tmux` (required — reference host), optionally `wezterm`.
- `task` (Taskwarrior) — the queue backend.
- `claude` (Claude Code CLI) on PATH.
- Neovim plugins: telescope.nvim + plenary.nvim (and octo.nvim, diffview.nvim,
  toggleterm.nvim, which-key.nvim for the full feature set).

**2. Install the plugin** with my plugin manager. For lazy.nvim:
```lua
{
  "behoof4mind/office.nvim",
  event = "VeryLazy",
  dependencies = { "nvim-telescope/telescope.nvim", "nvim-lua/plenary.nvim" },
  keys = {
    { "<leader>go", "<cmd>Office<cr>", desc = "Office cockpit" },
    { "<leader>gC", "<cmd>Office chief<cr>", desc = "Office chief" },
  },
  config = function() require("office").setup(require("my_office_profile")) end,
}
```

**3. Create my profile** (`my_office_profile.lua` on my Lua path), based on
`examples/example_profile.lua` in the repo. Ask me about and fill in:
- `queue` — taskwarrior adapter + a filter (e.g. `status:pending`).
- `agents` — the Claude agents I actually have (check `~/.claude/agents/`, project
  `.claude/agents/`, or plugins). Each is `claude --agent <name> {prompt}` wrapped in a login
  shell so it inherits my PATH; `{prompt}` is replaced with the task's context.
- `actions` — hotkeys that launch agents (e.g. `o` = review, `i` = implement) + the tag each sets.
- `chief` — just `{ identity = "..." }`; the built-in brief is fine to start.
- `watchers` (optional) — `sources` (e.g. a Slack channel), `triggers`, and an
  `allowed_tools` MCP allowlist (+ `Bash` so it can `task add`). Verify the MCP is available
  to the CLI with `claude mcp list` before relying on it.
- `paths` — where my briefs / epics / drafts live.

**4. Verify** — run `:checkhealth office`, then `:Office` (or `<leader>go`) to open the
cockpit, and `<leader>gC` / `c` to open the chief.

**5. Teach me the keys** (on the queue): `o`/`i` launch agents · `<CR>` focus · `d` done ·
`u` undo · `s` attach · `w` pop a session into a real terminal tab · `x` kill a session ·
`1`/`2`/`3` switch panes · `?` full help.

## Important
- The agents are **my own** Claude agents — I define them; the plugin only launches and tracks them.
- **Draft-only** safety is non-negotiable; nothing goes out without me.
- Don't assume my tools or names — ask, and confirm before writing to my config.
