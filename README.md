# office.nvim

A domain-agnostic Neovim (LazyVim) cockpit for running a personal "office" of Claude agents
over a task queue — see the prioritized queue, read briefs, review PRs, and launch
review/implement agents without leaving the editor. The long-running agents run **detached**
(tmux / wezterm), so closing or crashing Neovim never kills them.

Nothing about your company, tools, repos, or channels is baked in — everything comes from a
user-supplied **office profile**. The plugin never sends, posts, or merges: all outward work
stops at a draft.

## Features

- **Office tab** — a dedicated control room: full-width queue list + task-detail board + live
  session registry pane, lazygit/k9s-style, fully themeable via `profile.ui`.
- **Detached dispatch** — per-row hotkeys spawn agents in tmux/wezterm; they survive the editor.
- **Restart recovery** — state is snapshotted on every event; on restart living sessions
  reattach and dead ones are marked stale (never silently lost).
- **Content finder** — fuzzy-find tasks by description, annotations, refs, *and* artifact
  bodies; selecting jumps to the task's board.
- **Watchers** — background agents (detached, self-looping) scoped by an `allowed_tools`
  allowlist; triggers create queue drafts only.
- **Draft-only safety** — the plugin may open drafts and spawn sessions, never send outward.

## Requirements

- Neovim ≥ 0.10 (needs `vim.system` / `vim.uv`).
- **Claude Code CLI** — the `claude` command on PATH. The plugin launches `claude` for every
  agent, the chief, and every watcher; it configures nothing — it only wraps what you already run.
- `tmux` on PATH (reference host) — or `wezterm`.
- `task` (Taskwarrior) for the default queue adapter.
- Plugins: telescope.nvim, octo.nvim, diffview.nvim, toggleterm.nvim, which-key.nvim,
  plenary.nvim, and (optional) lazy-jira, nvim-web-devicons.
- Watchers: your machine's Claude must already have the relevant MCP servers + access
  configured — the plugin scopes but does not configure them.

## Install (lazy.nvim)

```lua
{
  "behoof4mind/office.nvim",
  dependencies = {
    "nvim-telescope/telescope.nvim", "pwntester/octo.nvim",
    "sindrets/diffview.nvim", "akinsho/toggleterm.nvim",
    "folke/which-key.nvim", "nvim-lua/plenary.nvim",
  },
  config = function()
    require("office").setup(require("my_office_profile")) -- YOUR profile, not an example
  end,
}
```

See [`examples/example_profile.lua`](examples/example_profile.lua) for a complete, commented
profile and `:help office` for the full schema. For how the pieces map onto Claude (agents,
the chief, watchers, MCP scoping), read [`docs/claude.md`](docs/claude.md).

## Setup (let Claude do it)

The profile wires the plugin to **your own** Claude agents, queue, and sources — so the fastest
way to configure it is to let Claude Code set it up for you. Open Claude Code in your dotfiles /
Neovim config and point it at the setup guide:

```
Read docs/office-setup.md from github.com/behoof4mind/office.nvim and walk me through it.
```

[`docs/office-setup.md`](docs/office-setup.md) is an interactive guide: Claude checks your
prerequisites (`claude`, `tmux`, `task`, plugins), inspects the agents you actually have in
`~/.claude/agents/`, and writes a profile for you — asking before it touches any config file.
Prefer to do it by hand? Copy [`examples/example_profile.lua`](examples/example_profile.lua) and
fill in your own values.

## Commands

| Command | Effect |
|---------|--------|
| `:Office` | open/focus the office tab |
| `:Office toggle` | toggle the office tab |
| `:Office chief` | toggle the chief orchestrator float |
| `:Office find` | content fuzzy finder |
| `:Office refresh` | re-read queue + reconcile sessions |
| `:Office sync` | run `profile.sync` now, refresh, report what changed |
| `:Office watchers` | list watchers + status |
| `:Office watch <name> start\|stop\|restart\|inspect` | manage a watcher |
| `:checkhealth office` | validate deps, profile, and host reachability |

## Default keymaps (on the queue list, overridable via `profile.keymaps`)

`<CR>` focus · `b` links · `p` PR · `t` ticket · `a` draft · `s` attach session ·
`w` pop session into a terminal tab · `d` done · `u` undo · `x` terminate session ·
`f` filter · `r` refresh · `R` sync sources now · `q` close · plus each `profile.actions` key (e.g. `o`/`i`).

Pane navigation (in the office tab): `1`/`2`/`3` switch panes · `z` zoom the active pane ·
`c` toggle the chief · `?` full help. For a global key to the chief, bind `:Office chief` in your plugin spec (see Install).

## Forced sync

`r` only re-reads the queue. `R` first runs every `profile.sync` command in parallel (pullers,
watcher wake-ups), then refreshes and shows a popup with the added and removed tasks and any
source that failed. While it runs, a progress popup ticks every second with a spinner and the
elapsed time; the command bar of the office UI shows the same progress and, afterwards, the
last result (`last sync 09:23: +2 -1`):

```lua
sync = {
  { name = "<puller>", command = { "systemctl", "--user", "start", "<puller>.service" } },
  { name = "<watcher>", command = { "<path-to-watcher-script>", "--sync" }, timeout = 300 },
},
```

Each command must exit once its source is synced. See `:help office-sync`.

## Development

Run the headless test suite (plenary.busted):

```sh
nvim --headless --noplugin -u tests/minimal_init.lua \
  -c "PlenaryBustedDirectory tests/ {minimal_init='tests/minimal_init.lua', sequential=true}"
```

Set `OFFICE_PLENARY_DIR` if plenary isn't auto-located, and `OFFICE_STATE_DIR` to redirect
state during tests. Lint/format with `luacheck lua/ tests/` and `stylua .`.

## Keeping the repository impersonal

The plugin is domain-agnostic: no organisation, host, ticket key or person belongs in
it. Real values live in your profile (`~/.config/office/profile.lua` by convention),
which is never part of this repository, and `examples/example_profile.lua` carries only
`<PLACEHOLDER>` values.

A guard enforces that on commit. Enable it once per clone:

```sh
git config core.hooksPath .githooks
```

`.githooks/pre-commit` scans the added lines of the staged diff and refuses the commit
when it sees an email address, an IP address, an absolute `/home` or `/Users` path, a
real Atlassian or Slack or self-hosted GitLab host, a private key header, or a GitHub,
GitLab, Slack, OpenAI or AWS token. Placeholders in angle brackets, `example.com`,
`localhost` and loopback addresses are ignored, so the shipped example profile passes.

Those rules are generic on purpose, so that publishing them reveals nothing. Words
specific to your employer or your name go in an untracked local file instead, one
extended regex per line:

```sh
$EDITOR ~/.config/office/denylist      # or set OFFICE_DENYLIST
```

Avoid a blanket `[A-Z]+-[0-9]+` rule there; it fires on `ISO-8601` and `SHA-256`. Name
your tracker's project key instead. A deliberate exception is `git commit --no-verify`.
