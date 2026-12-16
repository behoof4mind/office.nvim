-- The office tab (FR-001a): a dedicated tabpage of titled, rounded floating-window panes —
-- queue list + task-detail board + live session registry + a bottom command bar — laid out
-- lazygit/k9s-style. Native floats (no nui/snacks dep). Rendering delegates to ui.*.
local theme = require("office.ui.theme")

local M = {}

M._tab = nil
M._wins = {} -- pane -> win id
M._bufs = {} -- pane -> buf id

-- Titles shown in the box border (lazygit-style numbered sections).
local TITLES = {
  list = " [1] Queue ",
  board = " [2] Task ",
  sessions = " [3] Sessions ",
}

local function ui_cfg()
  local cfg = require("office").config()
  return cfg.ui or {}
end

local function valid()
  return M._tab and vim.api.nvim_tabpage_is_valid(M._tab)
end

local BUF_NAME = { list = "Office", board = "Office:task", sessions = "Office:sessions" }

local function make_buf(pane)
  local buf = vim.api.nvim_create_buf(false, true)
  vim.bo[buf].buftype = "nofile"
  vim.bo[buf].bufhidden = "wipe" -- wiped with the float on close -> name free to reuse
  vim.bo[buf].buflisted = false
  vim.bo[buf].swapfile = false
  vim.bo[buf].filetype = "office-" .. pane
  if BUF_NAME[pane] then
    pcall(vim.api.nvim_buf_set_name, buf, BUF_NAME[pane])
  end
  M._bufs[pane] = buf
  return buf
end

-- Open one boxed floating pane. box = {row,col,width,height} is the OUTER footprint
-- (border included); the window content is inset by the border.
local function open_pane(pane, box, title)
  local buf = make_buf(pane)
  local win = vim.api.nvim_open_win(buf, false, {
    relative = "editor",
    row = box.row,
    col = box.col,
    width = math.max(1, box.width - 2),
    height = math.max(1, box.height - 2),
    style = "minimal",
    border = theme.border(),
    title = title,
    title_pos = "left",
    zindex = 40,
  })
  vim.wo[win].winhighlight =
    "FloatBorder:OfficeBorder,FloatTitle:OfficeHeader,Normal:Normal,CursorLine:OfficeCursorLine"
  vim.wo[win].cursorline = pane == "list"
  vim.wo[win].wrap = false
  M._wins[pane] = win
  return win
end

M._active = "list"

--- The pane whose window is currently focused (or nil).
function M.current_pane()
  local cur = vim.api.nvim_get_current_win()
  for pane, win in pairs(M._wins) do
    if win == cur and pane ~= "cmd" then
      return pane
    end
  end
  return nil
end

-- Accent the border of the focused pane (like lazygit's active box) + refresh the command bar.
local function update_active()
  M._active = M.current_pane() or M._active
  for pane, win in pairs(M._wins) do
    if pane ~= "cmd" and vim.api.nvim_win_is_valid(win) then
      local focused = pane == M._active
      local border = focused and "OfficeBorderActive" or "OfficeBorder"
      vim.wo[win].winhighlight = ("FloatBorder:%s,FloatTitle:OfficeHeader,Normal:Normal,CursorLine:OfficeCursorLine"):format(
        border
      )
      if pane ~= "list" then
        vim.wo[win].cursorline = pane == M._active
      end
    end
  end
  require("office.ui.office")._render_cmdbar()
end

--- Focus a pane by name (1/2/3 keys).
function M.focus_pane(pane)
  local win = M._wins[pane]
  if win and vim.api.nvim_win_is_valid(win) then
    vim.api.nvim_set_current_win(win)
    update_active()
  end
end

-- Directional neighbours for the fixed layout (list left, board top-right, sessions bottom-right).
local ADJ = {
  list = { l = "board", L = "sessions" },
  board = { h = "list", j = "sessions" },
  sessions = { h = "list", k = "board" },
}

--- Move focus between panes by direction (<C-w> h/j/k/l).
function M.nav(dir)
  local cur = M.current_pane() or M._active
  local adj = ADJ[cur] or {}
  local target = adj[dir]
  -- Fallback for `l` from the list when board is hidden.
  if dir == "l" and not (target and M._wins[target]) then
    target = adj.L
  end
  if target and M._wins[target] then
    M.focus_pane(target)
  end
end

-- Compute box geometry for the chosen panes.
local function layout(panes, sizes)
  local W = vim.o.columns
  local H = vim.o.lines - vim.o.cmdheight - 1 -- leave cmdline + a status row
  local bar_h = 3 -- command bar (1 line + border)
  local body_h = H - bar_h
  local left_w = math.floor(W * (sizes.list or 0.5))
  local right_w = W - left_w

  local shown = {}
  for _, p in ipairs(panes) do
    shown[p] = true
  end

  local boxes = {}
  if shown.list then
    boxes.list =
      { row = 0, col = 0, width = (shown.board or shown.sessions) and left_w or W, height = body_h }
  end
  local rcol = shown.list and left_w or 0
  local rw = shown.list and right_w or W
  if shown.board and shown.sessions then
    local sess_h = math.min((sizes.sessions or 8) + 2, math.floor(body_h / 2))
    local board_h = body_h - sess_h
    boxes.board = { row = 0, col = rcol, width = rw, height = board_h }
    boxes.sessions = { row = board_h, col = rcol, width = rw, height = sess_h }
  elseif shown.board then
    boxes.board = { row = 0, col = rcol, width = rw, height = body_h }
  elseif shown.sessions then
    boxes.sessions = { row = 0, col = rcol, width = rw, height = body_h }
  end
  boxes.cmd = { row = body_h, col = 0, width = W, height = bar_h }
  return boxes
end

local function build(panes, sizes)
  vim.cmd("tabnew")
  M._tab = vim.api.nvim_get_current_tabpage()
  M._wins, M._bufs = {}, {}

  -- Keep the backdrop out of the bufferline; the focused pane (named "Office") labels the tab.
  vim.bo[vim.api.nvim_get_current_buf()].buflisted = false

  local boxes = layout(panes, sizes)
  for _, pane in ipairs({ "list", "board", "sessions" }) do
    if boxes[pane] then
      open_pane(pane, boxes[pane], TITLES[pane])
    end
  end
  -- Command bar (borderless-ish box with the keyhints).
  local cbuf = make_buf("cmd")
  local cwin = vim.api.nvim_open_win(cbuf, false, {
    relative = "editor",
    row = boxes.cmd.row,
    col = boxes.cmd.col,
    width = math.max(1, boxes.cmd.width - 2),
    height = 1,
    style = "minimal",
    border = theme.border(),
    zindex = 40,
  })
  vim.wo[cwin].winhighlight = "FloatBorder:OfficeBorder,Normal:Normal"
  M._wins.cmd = cwin

  -- Pane navigation (1/2/3, <C-w>hjkl, ?) on every pane.
  for _, pane in ipairs({ "list", "board", "sessions" }) do
    if M._bufs[pane] then
      M.attach_nav(M._bufs[pane])
    end
  end

  -- Keymaps + preview autocmd on the list.
  if M._wins.sessions then
    require("office.ui.sessions").attach_keymaps(M._bufs.sessions)
  end
  if M._wins.list then
    vim.api.nvim_set_current_win(M._wins.list)
    require("office.ui.list").attach_keymaps(M._bufs.list)

    local grp = vim.api.nvim_create_augroup("office.ui.events", { clear = true })
    vim.api.nvim_create_autocmd("CursorMoved", {
      group = grp,
      buffer = M._bufs.list,
      callback = function()
        M.preview(require("office.ui.list").current_id())
      end,
    })
    vim.api.nvim_create_autocmd("WinEnter", {
      group = grp,
      callback = function()
        if valid() then
          update_active()
        end
      end,
    })
    vim.api.nvim_create_autocmd("VimResized", {
      group = grp,
      callback = function()
        if valid() then
          M.relayout()
        end
      end,
    })
  end

  -- Poll the chief's status and reflect it in the command bar.
  M._chief_timer = (vim.uv or vim.loop).new_timer()
  M._chief_timer:start(300, 4000, function()
    vim.schedule(function()
      if not valid() then
        return
      end
      require("office.chief").status(function(state)
        M._chief_status = state
        M._render_cmdbar()
      end)
    end)
  end)

  update_active()
end

-- Keyhints relevant to the active pane (shown in the command bar).
local function hints_for(pane, k)
  if pane == "sessions" then
    return {
      { "<CR>/" .. k.attach, "attach" },
      { k.popout, "term tab" },
      { k.terminate, "kill" },
      { "1·2·3", "panes" },
      { "c", "chief" },
      { "?", "help" },
      { k.close, "close" },
    }
  elseif pane == "board" then
    return { { "1·2·3", "panes" }, { "?", "help" }, { k.close, "close" } }
  end
  -- list
  return {
    { k.focus, "open" },
    { k.links, "links" },
    { k.pr, "PR" },
    { k.attach, "attach" },
    { k.popout, "term tab" },
    { k.done, "done" },
    { k.undo, "undo" },
    { k.terminate, "kill" },
    { k.filter, "filter" },
    { "z", "zoom" },
    { "1·2·3", "panes" },
    { "c", "chief" },
    { "?", "help" },
    { k.close, "close" },
  }
end

local CMD_NS = vim.api.nvim_create_namespace("office.cmdbar")
M._chief_status = "off"

--- Re-render the command bar: chief status (left) + the active pane's keyhints.
function M._render_cmdbar()
  local buf = M._bufs.cmd
  if not buf or not vim.api.nvim_buf_is_valid(buf) then
    return
  end
  local k = require("office.ui.list").keymaps()
  local hints = theme.keyhint(hints_for(M._active, k))

  local has_chief = pcall(function()
    return require("office").config().chief
  end) and require("office").config().chief ~= nil
  local prefix, marks = "", {}
  if has_chief then
    local c = theme.chief_marker(M._chief_status)
    prefix = ("  %s %s   │ "):format(c.text, c.label)
    marks[#marks + 1] = { col = 2, len = #prefix - 4, hl = c.hl } -- highlight the marker + label
  end
  local sync_text, sync_hl = require("office.sync").status_line()
  if sync_text then
    local col = #prefix + (prefix == "" and 2 or 0)
    prefix = (prefix == "" and "  " or prefix) .. sync_text .. "   │ "
    marks[#marks + 1] = { col = col, len = #sync_text, hl = sync_hl }
  end

  vim.bo[buf].modifiable = true
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, { prefix .. hints:gsub("^%s+", "") })
  vim.bo[buf].modifiable = false
  vim.api.nvim_buf_clear_namespace(buf, CMD_NS, 0, -1)
  for _, mark in ipairs(marks) do
    pcall(
      vim.api.nvim_buf_set_extmark,
      buf,
      CMD_NS,
      0,
      mark.col,
      { end_col = mark.col + mark.len, hl_group = mark.hl }
    )
  end
end

--- Render every open pane.
function M.render()
  if not valid() then
    return
  end
  if M._bufs.list and vim.api.nvim_buf_is_valid(M._bufs.list) then
    require("office.ui.list").render(M._bufs.list)
  end
  if M._bufs.board and vim.api.nvim_buf_is_valid(M._bufs.board) then
    require("office.ui.board").render(M._bufs.board, require("office.queue").focused())
  end
  if M._bufs.sessions and vim.api.nvim_buf_is_valid(M._bufs.sessions) then
    require("office.ui.sessions").render(M._bufs.sessions)
  end
  M._render_cmdbar()
end

--- Floating help overlay listing keybindings (`?`).
function M.show_help()
  local k = require("office.ui.list").keymaps()
  local cfg = require("office").config()
  local tabs = require("office.dispatch").session_tabs()
  local lines = {
    " Office — keybindings",
    "",
    " Panes",
    "   1 / 2 / 3         focus Queue / Task / Sessions",
    "   <C-w> h/j/k/l     move between panes",
    "   z                 zoom / unzoom the active pane",
    "   c                 open / close the chief (persistent orchestrator)",
    "   ?                 toggle this help",
    "",
    " Queue",
    "   " .. k.focus .. "              open / focus task",
    "   j / k             move (board previews live)",
    "   " .. k.links .. "                 open task links in browser",
    "   " .. k.pr .. "                 open PR (diff + threads)",
    "   " .. k.tracker .. "                 open tracker ticket",
    "   "
      .. k.attach
      .. "                 "
      .. (tabs and "switch to the task's session tab" or "attach to the task's session (in editor)"),
    "   " .. k.popout .. "                 open the session in a real terminal tab",
    "   " .. k.done .. "                 mark the task done",
    "   " .. k.undo .. "                 undo the last Taskwarrior change",
    "   " .. k.terminate .. "                 terminate the task's session",
    "   " .. k.filter .. "                 filter / search",
    "   " .. k.refresh .. "                 refresh queue + sessions",
    "   " .. k.sync .. "                 sync sources now, then refresh",
    "   " .. k.close .. "                 close the office",
  }
  for key, action in pairs(cfg.actions or {}) do
    lines[#lines + 1] = "   " .. key .. "                 " .. (action.desc or ("action " .. key))
  end
  lines[#lines + 1] = ""
  lines[#lines + 1] = " Sessions"
  lines[#lines + 1] = "   <CR> / "
    .. k.attach
    .. (
      tabs and "          switch to the session's terminal tab"
      or "          attach to session under cursor (in editor)"
    )
  lines[#lines + 1] = "   "
    .. k.popout
    .. "                 open session under cursor in a terminal tab"
  lines[#lines + 1] = "   " .. k.terminate .. "                 terminate the session under cursor"
  lines[#lines + 1] = ""
  lines[#lines + 1] = " (press q, <Esc> or ? to close)"

  local buf = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  vim.bo[buf].modifiable = false
  vim.bo[buf].bufhidden = "wipe"
  local width, height = 56, #lines + 2
  local win = vim.api.nvim_open_win(buf, true, {
    relative = "editor",
    row = math.max(0, math.floor((vim.o.lines - height) / 2)),
    col = math.max(0, math.floor((vim.o.columns - width) / 2)),
    width = width,
    height = height,
    style = "minimal",
    border = theme.border(),
    title = " Help ",
    title_pos = "center",
    zindex = 80,
  })
  vim.wo[win].winhighlight = "FloatBorder:OfficeBorderActive,FloatTitle:OfficeHeader,Normal:Normal"
  for _, key in ipairs({ "q", "<Esc>", "?" }) do
    vim.keymap.set("n", key, function()
      pcall(vim.api.nvim_win_close, win, true)
    end, { buffer = buf, nowait = true })
  end
end

-- Pane navigation keymaps shared by every office pane buffer.
function M.attach_nav(buf)
  local map = function(lhs, fn)
    vim.keymap.set("n", lhs, fn, { buffer = buf, nowait = true })
  end
  map("1", function()
    M.focus_pane("list")
  end)
  map("2", function()
    M.focus_pane("board")
  end)
  map("3", function()
    M.focus_pane("sessions")
  end)
  for _, d in ipairs({ "h", "j", "k", "l" }) do
    map("<C-w>" .. d, function()
      M.nav(d)
    end)
  end
  map("z", M.zoom)
  map("c", function()
    require("office.chief").toggle()
  end)
  map("?", M.show_help)
end

--- Preview a task on the board WITHOUT changing focus/persisting (cursor movement).
function M.preview(id)
  if id and M._bufs.board and vim.api.nvim_buf_is_valid(M._bufs.board) then
    require("office.ui.board").render(M._bufs.board, id)
  end
end

M._zoomed = nil

--- Toggle zooming the active pane to the full body area (like tmux/lazygit zoom).
function M.zoom()
  if not valid() then
    return
  end
  local pane = M.current_pane()
  if not pane or not M._wins[pane] then
    return
  end
  if M._zoomed then
    M._zoomed = nil
    M.relayout()
  else
    M._zoomed = pane
    local W = vim.o.columns
    local body_h = vim.o.lines - vim.o.cmdheight - 1 - 3
    pcall(vim.api.nvim_win_set_config, M._wins[pane], {
      relative = "editor",
      row = 0,
      col = 0,
      width = math.max(1, W - 2),
      height = math.max(1, body_h - 2),
      zindex = 50,
    })
  end
  update_active()
end

-- Reposition floats on resize.
function M.relayout()
  M._zoomed = nil
  local ui = ui_cfg()
  local boxes =
    layout(ui.panes or { "list", "board", "sessions" }, ui.sizes or { list = 0.5, sessions = 8 })
  for _, pane in ipairs({ "list", "board", "sessions", "cmd" }) do
    local win, box = M._wins[pane], boxes[pane]
    if win and box and vim.api.nvim_win_is_valid(win) then
      pcall(vim.api.nvim_win_set_config, win, {
        relative = "editor",
        row = box.row,
        col = box.col,
        width = math.max(1, box.width - 2),
        height = pane == "cmd" and 1 or math.max(1, box.height - 2),
        zindex = 40, -- restore after a zoom
      })
    end
  end
  M.render()
end

--- Open (or focus) the office tab, then read the queue and render.
function M.open()
  theme.setup(ui_cfg())
  if valid() then
    vim.api.nvim_set_current_tabpage(M._tab)
    M.render()
    return
  end
  local ui = ui_cfg()
  build(ui.panes or { "list", "board", "sessions" }, ui.sizes or { list = 0.5, sessions = 8 })
  M.render()
  require("office.queue").refresh(function()
    M.render()
    local list = require("office.ui.list")
    if M._wins.list and vim.api.nvim_win_is_valid(M._wins.list) then
      local first = list.first_row()
      if first then
        pcall(vim.api.nvim_win_set_cursor, M._wins.list, { first, 0 })
        M.preview(list.current_id())
      end
    end
  end)
end

--- Close the office tab if open.
function M.close()
  if M._chief_timer then
    pcall(function()
      M._chief_timer:stop()
      M._chief_timer:close()
    end)
    M._chief_timer = nil
  end
  if valid() then
    vim.api.nvim_set_current_tabpage(M._tab)
    vim.cmd("tabclose")
  end
  M._tab, M._wins, M._bufs = nil, {}, {}
end

function M.toggle()
  if valid() then
    M.close()
  else
    M.open()
  end
end

--- Focus a task: render its board and move the list cursor onto it.
function M.focus(id)
  if not valid() then
    M.open()
  end
  if M._bufs.board and vim.api.nvim_buf_is_valid(M._bufs.board) then
    require("office.ui.board").render(M._bufs.board, id)
  end
  if M._wins.list and vim.api.nvim_win_is_valid(M._wins.list) then
    local row = require("office.ui.list").row_of(id)
    if row then
      vim.api.nvim_set_current_win(M._wins.list)
      pcall(vim.api.nvim_win_set_cursor, M._wins.list, { row, 0 })
    end
  end
end

return M
