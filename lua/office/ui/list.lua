-- Queue list pane (FR-001/002/003, FR-001b direct actions, FR-001g/h appearance).
-- Renders items as an aligned, colored table (marker · priority · description · project · note),
-- marks in-flight items, maps rows->ids, and binds per-row action hotkeys. Shows a clear
-- message when no profile / unreachable queue (FR-017 / edge cases).
local theme = require("office.ui.theme")

local M = {}

local NS = vim.api.nvim_create_namespace("office.list")
M._rows = {} -- buffer row (1-based) -> task id

local DESC_W = 52 -- description column width (display cells)

local DEFAULT_KEYS = {
  focus = "<CR>",
  filter = "f",
  links = "b",
  draft = "a",
  pr = "p",
  tracker = "t",
  attach = "s",
  popout = "w",
  done = "d",
  undo = "u",
  terminate = "x",
  close = "q",
  refresh = "r",
  sync = "R",
}

local function keymap_cfg()
  local cfg = require("office").config()
  return vim.tbl_extend("force", DEFAULT_KEYS, cfg.keymaps or {})
end

local function set_lines(buf, lines)
  vim.bo[buf].modifiable = true
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  vim.bo[buf].modifiable = false
end

-- Fit a string to w display cells: truncate with … or right-pad with spaces.
local function fit(s, w)
  s = s or ""
  local dw = vim.fn.strdisplaywidth(s)
  if dw > w then
    return vim.fn.strcharpart(s, 0, w - 1) .. "…"
  end
  return s .. string.rep(" ", w - dw)
end

-- Build a line from {text, hl} segments; returns the line + byte-ranged marks.
local function build(segments)
  local line, marks = "", {}
  for _, seg in ipairs(segments) do
    local start = #line
    line = line .. seg.text
    if seg.hl then
      marks[#marks + 1] = { s = start, e = #line, hl = seg.hl }
    end
  end
  return line, marks
end

local NO_EPIC = "\0"

--- Group items by epic_ref, keeping queue order inside each group and ordering groups by
--- their first item; items without an epic come last.
function M.group_by_epic(items)
  local groups, index = {}, {}
  for _, item in ipairs(items) do
    local key = item.epic_ref or NO_EPIC
    local g = index[key]
    if not g then
      g = { epic_ref = item.epic_ref, items = {} }
      index[key] = g
      if key ~= NO_EPIC then
        groups[#groups + 1] = g
      end
    end
    if not g.epic_title and item.epic_title and item.epic_title ~= "" then
      g.epic_title = item.epic_title
    end
    g.items[#g.items + 1] = item
  end
  if index[NO_EPIC] then
    groups[#groups + 1] = index[NO_EPIC]
  end
  return groups
end

local function group_by()
  local ok, cfg = pcall(require("office").config)
  return ok and (cfg.ui or {}).group_by or nil
end

local function latest_note(item)
  local anns = item.annotations or {}
  local last = anns[#anns]
  return last and last.text or ""
end

--- Render the queue into buf.
function M.render(buf)
  vim.api.nvim_buf_clear_namespace(buf, NS, 0, -1)
  M._rows = {}

  if not pcall(require("office").config) then
    set_lines(buf, {
      "",
      "  No office profile configured.",
      "",
      "  Call require('office').setup{ … } with your profile.",
      "  Fastest path: point Claude Code at docs/office-setup.md and let it",
      "  write the profile for you. Or copy examples/example_profile.lua.",
      "  See :help office for the full schema.",
    })
    return
  end

  local queue = require("office.queue")
  local items = queue.items()
  local all_marks = {} -- { row, s, e, hl }

  -- Header with counts.
  local in_flight = 0
  for _, it in ipairs(items) do
    if it.in_flight then
      in_flight = in_flight + 1
    end
  end
  local lines = {}
  local hdr, hmarks = build({
    { text = "  " },
    { text = ("%d tasks"):format(#items), hl = "OfficeCount" },
    { text = "  ·  " },
    { text = ("%d in-flight"):format(in_flight), hl = "OfficeActive" },
  })
  lines[#lines + 1] = hdr
  for _, m in ipairs(hmarks) do
    all_marks[#all_marks + 1] = { row = 0, s = m.s, e = m.e, hl = m.hl }
  end
  lines[#lines + 1] = ""

  if queue.error() then
    lines[#lines + 1] = "  ⚠ queue error: " .. queue.error()
    all_marks[#all_marks + 1] = { row = #lines - 1, s = 0, e = -1, hl = "OfficeBlocked" }
    lines[#lines + 1] = ""
  end

  if #items == 0 and not queue.error() then
    local cfg = require("office").config()
    local has_chief = cfg.chief ~= nil
    lines[#lines + 1] = "  (queue empty)"
    lines[#lines + 1] = ""
    lines[#lines + 1] = "  Fill the queue:"
    lines[#lines + 1] = '    • add one yourself:   task add "review PR 123"'
    if has_chief then
      lines[#lines + 1] = "    • open the chief (c) and ask it to triage / add work"
    else
      lines[#lines + 1] = "    • configure a chief to add/triage work for you"
    end
    lines[#lines + 1] = "    • enable a watcher to pull tasks from your sources"
    lines[#lines + 1] = ""
    lines[#lines + 1] = "  Keys:  ? help · c chief · r refresh · R sync · 1·2·3 panes"
    -- Mute the whole hint block (everything after the two header lines).
    for i = #lines - 7, #lines do
      all_marks[#all_marks + 1] = { row = i - 1, s = 0, e = -1, hl = "OfficeKeyHint" }
    end
  end

  local groups = group_by() == "epic" and M.group_by_epic(items) or { { items = items } }
  local grouped = #groups > 1 or (groups[1] and groups[1].epic_ref ~= nil)

  for gi, group in ipairs(groups) do
    if grouped then
      if gi > 1 then
        lines[#lines + 1] = ""
      end
      local title = group.epic_ref
          and (group.epic_ref .. (group.epic_title and ("  " .. group.epic_title) or ""))
        or "No epic"
      local line, marks = build({
        { text = "  ▾ " },
        { text = title, hl = "OfficeEpic" },
        { text = ("  (%d)"):format(#group.items), hl = "OfficeCount" },
      })
      lines[#lines + 1] = line
      for _, m in ipairs(marks) do
        all_marks[#all_marks + 1] = { row = #lines - 1, s = m.s, e = m.e, hl = m.hl }
      end
    end
    for _, item in ipairs(group.items) do
      local marker = theme.stage_marker(item.stage)
      local prio = theme.priority_badge(item.priority)
      local note = latest_note(item)
      local segs = {
        { text = grouped and "    " or "  " },
        { text = marker.text, hl = marker.hl },
        { text = " " },
        { text = prio.text, hl = prio.hl },
        { text = "  " },
        { text = fit(item.description or "", DESC_W) },
      }
      if item.project then
        segs[#segs + 1] = { text = "  " }
        segs[#segs + 1] = { text = "@" .. item.project, hl = "OfficeProject" }
      end
      if note ~= "" then
        segs[#segs + 1] = { text = "   " }
        segs[#segs + 1] = { text = fit(note, 30), hl = "OfficeNote" }
      end
      local line, marks = build(segs)
      lines[#lines + 1] = line
      local row = #lines - 1
      M._rows[#lines] = item.id
      for _, m in ipairs(marks) do
        all_marks[#all_marks + 1] = { row = row, s = m.s, e = m.e, hl = m.hl }
      end
    end
  end

  set_lines(buf, lines)
  for _, m in ipairs(all_marks) do
    local opts = m.e == -1 and { end_line = m.row + 1, hl_group = m.hl }
      or { end_col = m.e, hl_group = m.hl }
    pcall(vim.api.nvim_buf_set_extmark, buf, NS, m.row, m.s, opts)
  end
end

--- Resolved keymaps (for the command bar).
function M.keymaps()
  return keymap_cfg()
end

--- Smallest task row (first selectable item), or nil.
function M.first_row()
  local min
  for r in pairs(M._rows) do
    if not min or r < min then
      min = r
    end
  end
  return min
end

--- Buffer row for a task id (or nil).
function M.row_of(id)
  for row, task_id in pairs(M._rows) do
    if task_id == id then
      return row
    end
  end
  return nil
end

--- Task id under the cursor in the list window.
function M.current_id()
  local win = require("office.ui.office")._wins.list
  if not win or not vim.api.nvim_win_is_valid(win) then
    return nil
  end
  local row = vim.api.nvim_win_get_cursor(win)[1]
  return M._rows[row]
end

local function with_current(fn)
  return function()
    local id = M.current_id()
    if id then
      fn(id)
    end
  end
end

--- Bind buffer-local hotkeys (FR-001b, FR-005). Overridable via profile.keymaps.
function M.attach_keymaps(buf)
  local cfg = require("office").config()
  local k = keymap_cfg()
  local function map(lhs, fn, desc)
    if lhs and lhs ~= "" then
      vim.keymap.set("n", lhs, fn, { buffer = buf, nowait = true, desc = "Office: " .. desc })
    end
  end

  map(
    k.focus,
    with_current(function(id)
      require("office.queue").focus(id)
    end),
    "focus task"
  )
  map(k.filter, function()
    vim.ui.input(
      { prompt = "Filter: ", default = require("office.queue").filter() or "" },
      function(term)
        if term ~= nil then
          require("office.queue").set_filter(term)
          require("office.ui.office").render()
        end
      end
    )
  end, "filter")
  map(
    k.links,
    with_current(function(id)
      require("office.integrations.pr").open_links(require("office.queue").get(id))
    end),
    "open links"
  )
  map(
    k.draft,
    with_current(function(id)
      require("office.artifacts").open_draft(require("office.queue").get(id))
    end),
    "open draft"
  )
  map(
    k.pr,
    with_current(function(id)
      require("office.integrations.pr").open(require("office.queue").get(id))
    end),
    "open PR"
  )
  map(
    k.tracker,
    with_current(function(id)
      require("office.integrations.tracker").open(require("office.queue").get(id))
    end),
    "open ticket"
  )
  map(
    k.attach,
    with_current(function(id)
      require("office.dispatch").attach(id)
    end),
    "attach session"
  )
  map(
    k.popout,
    with_current(function(id)
      local sess = require("office.state.registry").any_session_for_task(id)
      if sess then
        require("office.dispatch").popout(sess)
      else
        require("office.log").warn("no session on this task")
      end
    end),
    "open session in terminal tab"
  )
  map(
    k.done,
    with_current(function(id)
      require("office.queue").done(id, function()
        require("office.ui.office").render()
      end)
    end),
    "mark task done"
  )
  map(k.undo, function()
    if vim.fn.confirm("Undo the last Taskwarrior change?", "&Undo\n&Cancel", 2) == 1 then
      require("office.queue").undo(function()
        require("office.ui.office").render()
      end)
    end
  end, "undo last change")
  map(
    k.terminate,
    with_current(function(id)
      require("office.dispatch").terminate(id)
    end),
    "terminate session"
  )
  map(k.refresh, function()
    require("office").refresh()
  end, "refresh")
  map(k.sync, function()
    require("office").sync()
  end, "sync sources + refresh")
  map(k.close, function()
    require("office.ui.office").close()
  end, "close")

  -- Profile-defined action keys (FR-005): each action's hotkey dispatches on the current item.
  for key, action in pairs(cfg.actions or {}) do
    map(
      key,
      with_current(function(id)
        require("office.dispatch").act(key, id)
      end),
      action.desc or ("action " .. key)
    )
  end
end

return M
