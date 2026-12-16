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

--- Open the item's links (PR, ticket) in the browser (keymap `b`).
function M.open_links(item)
  if not item then
    return log.warn("no task selected")
  end
  local links = {}
  if item.pr_ref then
    links[#links + 1] = item.pr_ref
  end
  local ticket_url = require("office.integrations.tracker").url(item)
  if ticket_url then
    links[#links + 1] = ticket_url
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
