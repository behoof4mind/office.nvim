-- Tracker integration (FR-014): open a task's ticket via the profile's configured provider
-- (lazy-jira by default). Read-only — just opens the ticket.
local log = require("office.log")

local M = {}

local function tracker_cfg()
  local cfg = require("office").config()
  return (cfg.integrations or {}).tracker or {}
end

--- Open the item's tracker ticket (keymap `t`).
function M.open(item)
  if not item or not item.ticket_ref then
    return log.warn("task has no ticket")
  end
  local tc = tracker_cfg()

  -- Preferred: the author's lazy-jira plugin, when configured + present.
  if tc.provider == "lazy-jira" then
    local ok, lazy_jira = pcall(require, "lazy-jira")
    if ok and type(lazy_jira.open) == "function" then
      return lazy_jira.open(item.ticket_ref)
    end
  end

  -- Fallback: open the ticket URL in a browser.
  if tc.site then
    local site = tc.site:gsub("/+$", "")
    if not site:match("^https?://") then
      site = "https://" .. site
    end
    local url = site .. "/browse/" .. item.ticket_ref
    if vim.ui.open then
      return vim.ui.open(url)
    end
  end

  log.warn("no tracker provider/site configured to open " .. item.ticket_ref)
end

return M
