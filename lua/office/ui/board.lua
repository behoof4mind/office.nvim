-- Task-detail board (FR-001c): on focus, show a task's meta, links, live session status, and
-- annotations. Reads the focused task from the queue and (when present) its session.
local theme = require("office.ui.theme")

local M = {}

local NS = vim.api.nvim_create_namespace("office.board")

local function set_lines(buf, lines)
  vim.bo[buf].modifiable = true
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  vim.bo[buf].modifiable = false
end

--- Render the board for a focused task id (may be nil).
function M.render(buf, id)
  vim.api.nvim_buf_clear_namespace(buf, NS, 0, -1)
  if not id then
    set_lines(buf, { "  (no task focused — press <CR> on a queue item)" })
    return
  end
  local item = require("office.queue").get(id)
  if not item then
    set_lines(buf, { "  (task not found)" })
    return
  end

  local lines = {}
  lines[#lines + 1] = "# " .. (item.description or "(untitled)")
  lines[#lines + 1] = ""
  local meta = {}
  if item.priority then
    meta[#meta + 1] = "priority: " .. item.priority
  end
  if item.project then
    meta[#meta + 1] = "project: " .. item.project
  end
  meta[#meta + 1] = "stage: " .. (item.stage or "idle")
  lines[#lines + 1] = table.concat(meta, "   ")
  if #(item.tags or {}) > 0 then
    lines[#lines + 1] = "tags: " .. table.concat(item.tags, " ")
  end
  if item.pr_ref then
    lines[#lines + 1] = "PR: " .. item.pr_ref
  end
  if item.ticket_ref then
    lines[#lines + 1] = "ticket: " .. item.ticket_ref
  end
  if item.epic_ref then
    lines[#lines + 1] = "epic: "
      .. item.epic_ref
      .. (item.epic_title and (" " .. item.epic_title) or "")
  end

  -- Dependency relationships (scope / blocking).
  local function desc_of(tid)
    local t = require("office.queue").get(tid)
    return t and t.description or tid
  end
  for _, dep in ipairs(item.blocked_by or {}) do
    lines[#lines + 1] = "⛔ blocked by: " .. desc_of(dep)
  end
  for _, dep in ipairs(item.blocks or {}) do
    lines[#lines + 1] = "→ blocks: " .. desc_of(dep)
  end

  -- Live session status (registry; US2/US3).
  local ok, registry = pcall(require, "office.state.registry")
  if ok then
    local sess = registry.for_task and registry.for_task(id)
    if sess then
      local mark = theme.status_marker(sess.status)
      lines[#lines + 1] = ""
      lines[#lines + 1] = ("session: %s [%s]  host=%s"):format(
        sess.agent or "?",
        mark.text,
        sess.host or "?"
      )
      if sess.outcome then
        lines[#lines + 1] = "outcome: " .. sess.outcome
      end
    end
  end

  if #(item.annotations or {}) > 0 then
    lines[#lines + 1] = ""
    lines[#lines + 1] = "## notes"
    for _, a in ipairs(item.annotations) do
      lines[#lines + 1] = "  • " .. (a.text or "")
    end
  end

  set_lines(buf, lines)
  pcall(vim.api.nvim_buf_set_extmark, buf, NS, 0, 0, { end_line = 1, hl_group = "OfficeHeader" })
end

return M
