-- PR review in-editor (FR-013) — READ-ONLY (FR-015). Opens the diff (diffview) and threads
-- (octo) for a task carrying a PR ref; the agent's verdict is shown on the board. This module
-- never comments, merges, or sends — enforced by safety_spec.
local log = require("office.log")

local M = {}

local function pr_number(ref)
  return ref and ref:match("/pull/(%d+)")
    or (ref and ref:match("#(%d+)"))
    or (ref and ref:match("(%d+)$"))
end

-- Resolve a ticket ref to a browsable URL. `ticket_ref` is usually a bare key (e.g. PROJ-123,
-- parsed by the queue adapter), which is not a URL — expand it via the profile's tracker site
-- so `b` opens tracker-only tasks too. An already-absolute URL is returned unchanged.
local function ticket_url(ref)
  if not ref then
    return nil
  end
  if ref:match("^https?://") then
    return ref
  end
  local ok, cfg = pcall(require("office").config)
  local site = ok
    and cfg
    and cfg.integrations
    and cfg.integrations.tracker
    and cfg.integrations.tracker.site
  if not site or site == "" then
    return nil
  end
  site = site:gsub("/+$", "")
  if not site:match("^https?://") then
    site = "https://" .. site
  end
  return site .. "/browse/" .. ref
end

--- Open the item's links (PR, ticket) in the browser (keymap `b`).
function M.open_links(item)
  if not item then
    return log.warn("no task selected")
  end
  local links = {}
  if item.pr_ref then
    links[#links + 1] = item.pr_ref
  end
  if item.ticket_ref then
    links[#links + 1] = ticket_url(item.ticket_ref)
  end
  if #links == 0 then
    return log.warn("task has no links")
  end
  local opened = 0
  for _, url in ipairs(links) do
    if url and url:match("^https?://") and vim.ui.open then
      vim.ui.open(url)
      opened = opened + 1
    end
  end
  if opened == 0 then
    log.warn("task has no openable link (tracker site configured?)")
  end
end

--- Open the PR for review: diff + threads, read-only (keymap `p`).
function M.open(item)
  if not item or not item.pr_ref then
    return log.warn("task has no PR")
  end
  local num = pr_number(item.pr_ref)
  local has_octo = pcall(require, "octo")
  if has_octo and num then
    -- `Octo pr edit` opens the PR (threads/diff) read-only from our perspective.
    vim.cmd("Octo pr edit " .. num)
    return
  end
  if pcall(require, "diffview") then
    vim.cmd("DiffviewOpen")
    return
  end
  -- Fallback: open the PR in a browser.
  M.open_links(item)
end

return M
