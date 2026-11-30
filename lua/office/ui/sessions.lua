-- Live session registry pane (FR-011 display, FR-025 watcher status). Shows task sessions and
-- watcher sessions with a readable label (task description, not the raw uuid), status + uptime,
-- plus stale/terminated history (never dropped). <CR>/s attaches the session under the cursor.
local theme = require("office.ui.theme")

local M = {}

local NS = vim.api.nvim_create_namespace("office.sessions")
M._rows = {} -- buffer row (1-based) -> { kind = "task"|"watcher", key = <id|name> }

local function set_lines(buf, lines, marks)
  vim.bo[buf].modifiable = true
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  vim.bo[buf].modifiable = false
  vim.api.nvim_buf_clear_namespace(buf, NS, 0, -1)
  for _, m in ipairs(marks or {}) do
    pcall(
      vim.api.nvim_buf_set_extmark,
      buf,
      NS,
      m.row,
      m.col or 0,
      { end_col = m.col_end, hl_group = m.hl }
    )
  end
end

local function uptime(started_at)
  if not started_at or started_at == 0 then
    return ""
  end
  local secs = os.time() - started_at
  if secs < 60 then
    return secs .. "s"
  elseif secs < 3600 then
    return math.floor(secs / 60) .. "m"
  else
    return math.floor(secs / 3600) .. "h"
  end
end

-- Tags that mean "this task is waiting on the operator" (the agent sets one, draft-only).
local ATTENTION_TAGS = { ["needs-action"] = true, ["needs-input"] = true, ["blocked"] = true }

-- Does a living task session need the operator's attention?
local function needs_attention(sess)
  if sess.kind ~= "task" or sess.status ~= "living" then
    return false
  end
  local item = require("office.queue").get(sess.task_id)
  for _, t in ipairs(item and item.tags or {}) do
    if ATTENTION_TAGS[t] then
      return true
    end
  end
  return false
end

-- A readable label: task description (truncated) for task sessions, watcher name otherwise.
local function label_for(sess)
  if sess.kind == "watcher" then
    return sess.watcher or "?"
  end
  local item = require("office.queue").get(sess.task_id)
  local desc = item and item.description or sess.task_id or "?"
  if #desc > 40 then
    desc = desc:sub(1, 39) .. "…"
  end
  return desc
end

function M.render(buf)
  M._rows = {}
  local ok, registry = pcall(require, "office.state.registry")
  if not ok then
    set_lines(buf, { "  (no sessions)" })
    return
  end
  local lines, marks = {}, {}

  local function row_for(sess)
    local attention = needs_attention(sess)
    local mark = attention and theme.attention_marker() or theme.status_marker(sess.status)
    local label = label_for(sess)
    if sess.kind == "task" and sess.agent then
      label = label .. " ·" .. sess.agent -- disambiguate team members (role)
    end
    if attention then
      label = label .. "  ← needs you"
    end
    local text =
      string.format("%s %-44s %s %s", mark.text, label, sess.host or "?", uptime(sess.started_at))
    lines[#lines + 1] = text
    marks[#marks + 1] = { row = #lines - 1, col_end = #mark.text, hl = mark.hl }
    return #lines
  end

  local function section(title, map)
    local any = false
    for _, sess in pairs(map or {}) do
      if not any then
        lines[#lines + 1] = title
        any = true
      end
      M._rows[row_for(sess)] = sess
    end
  end

  local reg = registry.snapshot_view and registry.snapshot_view()
    or { by_task = {}, by_watcher = {}, by_name = {}, history = {} }
  -- Plugin-owned task sessions + discovered (chief/terminal-spawned) team sessions.
  local tasks = {}
  for k, s in pairs(reg.by_task) do
    tasks[k] = s
  end
  for k, s in pairs(reg.by_name or {}) do
    tasks[k] = s
  end
  section("tasks:", tasks)
  section("watchers:", reg.by_watcher)

  if reg.history and #reg.history > 0 then
    lines[#lines + 1] = "history:"
    for _, sess in ipairs(reg.history) do
      row_for(sess) -- history rows are not attachable
    end
  end

  if #lines == 0 then
    lines[1] = "  (no sessions)"
  end
  set_lines(buf, lines, marks)
end

--- The session under the cursor in the sessions window (or nil).
function M.current()
  local win = require("office.ui.office")._wins.sessions
  if not win or not vim.api.nvim_win_is_valid(win) then
    return nil
  end
  local row = vim.api.nvim_win_get_cursor(win)[1]
  return M._rows[row]
end

local function attach_current()
  local sess = M.current()
  if sess then
    require("office.dispatch").open_session(sess)
  end
end

local function popout_current()
  local sess = M.current()
  if sess then
    require("office.dispatch").popout(sess)
  end
end

local function kill_current()
  local sess = M.current()
  if sess then
    require("office.dispatch").kill_session(sess)
  end
end

--- Bind session-pane keys: <CR>/s attach in editor, w pop to a terminal tab, x terminate.
function M.attach_keymaps(buf)
  local function map(lhs, fn, desc)
    vim.keymap.set("n", lhs, fn, { buffer = buf, nowait = true, desc = "Office: " .. desc })
  end
  map("<CR>", attach_current, "attach session")
  map("s", attach_current, "attach session")
  map("w", popout_current, "open in terminal tab")
  map("x", kill_current, "terminate session")
end

return M
