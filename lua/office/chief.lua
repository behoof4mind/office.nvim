-- The chief: a persistent, detached tmux session running an interactive Claude that
-- orchestrates the office (manages the queue, spawns/monitors worker sessions, reports).
-- Opened as a floating terminal that ATTACHES to the tmux session, so closing the float just
-- detaches (the chief keeps running) and it survives Neovim restarts. tmux is required here —
-- an attach client embeds in an nvim terminal; a wezterm pane cannot.
local system = require("office.util.system")
local log = require("office.log")

local M = {}

local SESSION = "office_chief"
M._win, M._buf, M._zoomed = nil, nil, false

local DEFAULT_BRIEF = [[
You are the CHIEF of a personal "office" of Claude agents, driven from Neovim (office.nvim).

Your job:
- Manage the work queue in Taskwarrior: `task add`, `task <id> modify`, set dependencies
  with `depends:<uuid>`, tag `+needs-action` when a task needs the human, annotate progress.
- Spawn and monitor worker sessions. A worker is a detached tmux session named
  `office_<taskid>_<role>` running `claude --agent <role> "<task context>"`. Spawn with:
    tmux new-session -d -s office_<taskid>_<role> fish -l -i -c 'claude --agent <role> "<prompt>"'
  Use the agent/role names the operator defined in their Claude setup (e.g. a review team of
  a security reviewer, a scope reviewer, and a compatibility reviewer).
- Report status by reading `task export` and `tmux ls` / `tmux capture-pane`.

Rules:
- DRAFT-ONLY: never send, post, reply, or merge to any external system. You prepare drafts
  and spawn sessions; a human acts on anything outward.
- Keep the human in the loop: when you need a decision, tag the task `+needs-action`.
]]

local function chief_cfg()
  local cfg = require("office").config()
  return cfg.chief or {}
end

-- Build the argv that the tmux session runs. A profile chief.command wins; otherwise launch
-- plain claude with the brief appended from a file (keeps the long brief out of the argv).
local function build_command()
  local c = chief_cfg()
  if c.command then
    return c.command
  end
  local dir = vim.fs.joinpath(vim.fn.stdpath("state"), "office.nvim")
  vim.fn.mkdir(dir, "p")
  local path = vim.fs.joinpath(dir, "chief_brief.md")
  local fd = io.open(path, "w")
  if fd then
    fd:write(c.brief or DEFAULT_BRIEF)
    fd:close()
  end
  return {
    "fish",
    "-l",
    "-i",
    "-c",
    "claude --append-system-prompt-file " .. vim.fn.shellescape(path),
  }
end

-- Ensure the detached chief tmux session exists, then cb().
local function ensure_session(cb)
  if not system.has_exe("tmux") then
    return log.error("chief requires tmux on PATH")
  end
  -- Hide tmux's status bar (the nvim float is the frame) and enable mouse scroll, then continue.
  local function ready()
    system.run(
      { "tmux", "set-option", "-t", SESSION, "status", "off" },
      { quiet = true },
      function()
        system.run(
          { "tmux", "set-option", "-t", SESSION, "mouse", "on" },
          { quiet = true },
          function()
            cb()
          end
        )
      end
    )
  end
  system.run({ "tmux", "has-session", "-t", SESSION }, { quiet = true }, function(alive)
    if alive then
      return ready()
    end
    local argv = vim.list_extend({ "tmux", "new-session", "-d", "-s", SESSION }, build_command())
    system.run(argv, {}, function(ok, _, err)
      if not ok then
        log.error("chief: could not start session: " .. tostring(err))
      end
      ready()
    end)
  end)
end

local function geometry()
  local W, H = vim.o.columns, vim.o.lines
  if M._zoomed then
    return W - 2, H - vim.o.cmdheight - 3, 0, 0
  end
  local width = math.floor(W * 0.82)
  local height = math.floor(H * 0.82)
  return width, height, math.floor((H - height) / 2), math.floor((W - width) / 2)
end

local function place()
  if not (M._win and vim.api.nvim_win_is_valid(M._win)) then
    return
  end
  local width, height, row, col = geometry()
  pcall(vim.api.nvim_win_set_config, M._win, {
    relative = "editor",
    row = row,
    col = col,
    width = width,
    height = height,
  })
end

function M.is_open()
  return M._win and vim.api.nvim_win_is_valid(M._win)
end

--- Close the float (detaches tmux; the chief keeps running).
function M.close()
  if M.is_open() then
    pcall(vim.api.nvim_win_close, M._win, true)
  end
  M._win, M._buf = nil, nil
end

--- Zoom / unzoom the chief float.
function M.zoom()
  M._zoomed = not M._zoomed
  place()
end

local function open()
  ensure_session(function()
    local buf = vim.api.nvim_create_buf(false, true)
    M._buf = buf
    local width, height, row, col = geometry()
    M._win = vim.api.nvim_open_win(buf, true, {
      relative = "editor",
      row = row,
      col = col,
      width = width,
      height = height,
      style = "minimal",
      border = require("office.ui.theme").border(),
      title = " Chief ",
      title_pos = "center",
      footer = " <C-q> close · <C-w>z zoom · <C-o> scroll ",
      footer_pos = "right",
      zindex = 60,
    })
    vim.wo[M._win].winhighlight =
      "FloatBorder:OfficeBorderActive,FloatTitle:OfficeHeader,FloatFooter:OfficeKeyHint,Normal:Normal"
    local chan = vim.fn.jobstart({ "tmux", "attach", "-t", SESSION }, { term = true })

    -- A TermOpen autocmd may bind <Esc> to leave terminal mode; the chief hosts a
    -- full TUI that needs the key itself (permission dialogs close on <Esc>).
    pcall(vim.keymap.del, "t", "<Esc>", { buffer = buf })

    -- Controls. <cmd> mappings fire reliably in terminal mode (no mode switch needed).
    -- <C-q> is the simplest close; <C-w>q/<C-w>z mirror window-style chords.
    local function cmap(modes, lhs, fn)
      vim.keymap.set(
        modes,
        lhs,
        "<cmd>lua require('office.chief')." .. fn .. "()<cr>",
        { buffer = buf, nowait = true }
      )
    end
    cmap({ "t", "n" }, "<C-q>", "close")
    cmap({ "t", "n" }, "<C-w>q", "close")
    cmap({ "t", "n" }, "<C-w>z", "zoom")
    cmap("n", "q", "close")
    cmap("n", "z", "zoom")
    -- <C-o>: enter tmux copy (scroll) mode — sends `prefix [` (C-b [). Scroll with
    -- arrows / PageUp / <C-u>/<C-d>; `q` exits back to the chief.
    vim.keymap.set("t", "<C-o>", function()
      vim.fn.chansend(chan, "\2[")
    end, { buffer = buf, nowait = true })
    vim.cmd("startinsert")
  end)
end

-- Markers that mean the chief is waiting on a human decision / working / done, scraped from
-- the Claude Code TUI in the chief's tmux pane.
local WAITING =
  { "Do you want to proceed", "Esc to cancel", "❯ 1.", "No, and tell Claude", "│ Do you" }
local WORKING = { "esc to interrupt", "interrupt)", "Waiting…", "✻", "Thinking" }

--- Report the chief's state: "off" (no session), "waiting" (needs you), "working", or "idle".
--- cb(state).
function M.status(cb)
  if not system.has_exe("tmux") then
    return cb("off")
  end
  system.run({ "tmux", "capture-pane", "-p", "-t", SESSION }, { quiet = true }, function(ok, out)
    if not ok then
      return cb("off")
    end
    local t = out or ""
    for _, m in ipairs(WAITING) do
      if t:find(m, 1, true) then
        return cb("waiting")
      end
    end
    for _, m in ipairs(WORKING) do
      if t:find(m, 1, true) then
        return cb("working")
      end
    end
    cb("idle")
  end)
end

--- Toggle the chief float (open attaches, close detaches — session persists either way).
function M.toggle()
  if M.is_open() then
    M.close()
  else
    open()
  end
end

return M
