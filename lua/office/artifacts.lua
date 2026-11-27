-- Artifacts (FR-012): open briefs/epics/drafts as editable markdown buffers from profile.paths.
-- Moving text between them is just normal editor yank/paste — the point of being in the editor.
local log = require("office.log")

local M = {}

local function paths()
  local cfg = require("office").config()
  return cfg.paths or {}
end

--- Open a file path as a markdown buffer (used by the finder's artifact jump too).
function M.open_path(path)
  if not path or path == "" then
    return
  end
  local expanded = vim.fn.expand(path)
  vim.cmd("edit " .. vim.fn.fnameescape(expanded))
  if vim.bo.filetype == "" then
    vim.bo.filetype = "markdown"
  end
end

-- Resolve the file for an item of a given kind, creating the parent dir if needed.
local function file_for(item, dir_key)
  local dir = paths()[dir_key]
  if not dir or dir == "" then
    log.warn("no '" .. dir_key .. "' path configured in profile.paths")
    return nil
  end
  local expanded = vim.fn.expand(dir)
  if vim.fn.isdirectory(expanded) == 0 then
    log.warn("configured path does not exist: " .. expanded)
    -- Still allow opening a new buffer there; create the dir so a save succeeds.
    vim.fn.mkdir(expanded, "p")
  end
  return vim.fs.joinpath(expanded, (item.id or "draft") .. ".md")
end

--- Open the draft for a task (keymap `a`). Creates a new buffer if the file is absent.
function M.open_draft(item)
  if not item then
    return log.warn("no task selected")
  end
  local file = file_for(item, "drafts")
  if file then
    M.open_path(file)
  end
end

--- Open a brief/epic/draft explicitly.
function M.open_kind(item, kind)
  if not item then
    return log.warn("no task selected")
  end
  local key = ({ brief = "briefs", epic = "epics", draft = "drafts" })[kind]
  local file = key and file_for(item, key)
  if file then
    M.open_path(file)
  end
end

return M
