-- Fuzzy finder (FR-001d/e/f, research.md R4/R10). Searches task CONTENT — description, tags,
-- project, annotations, PR/ticket refs, and (when enabled) the bodies of artifacts under
-- profile.paths. Selecting a result switches focus to the task's board and opens the matching
-- artifact buffer on a body hit. The core (build_entries/match/resolve) is pure + testable;
-- telescope is only the presentation shell (vim.ui.select fallback when absent).
local M = {}

local KIND_BY_DIR = { briefs = "brief", epics = "epic", drafts = "draft" }

-- Default artifact reader: {kind,dir} -> list of { path, kind, text } for *.md files.
local function default_reader(paths)
  local files = {}
  for key, dir in pairs(paths or {}) do
    local kind = KIND_BY_DIR[key] or "draft"
    local expanded = vim.fn.expand(dir)
    for name, typ in vim.fs.dir(expanded) do
      if typ == "file" and name:match("%.md$") then
        local full = vim.fs.joinpath(expanded, name)
        local fd = io.open(full, "r")
        if fd then
          files[#files + 1] = { path = full, kind = kind, text = fd:read("*a") or "" }
          fd:close()
        end
      end
    end
  end
  return files
end

-- A file is linked to a task when the task id appears in its path or body.
local function artifacts_for(item, files)
  local out = {}
  for _, f in ipairs(files or {}) do
    if f.path:find(item.id, 1, true) or f.text:find(item.id, 1, true) then
      out[#out + 1] = f
    end
  end
  return out
end

--- Build finder entries (pure; `files` injectable for tests).
---@param items table[]            queue items
---@param opts table               { paths=, include_bodies=, files= }
---@return table[] entries         { task_id, display, base, artifacts }
function M.build_entries(items, opts)
  opts = opts or {}
  local files = opts.files
  if files == nil and opts.include_bodies then
    files = default_reader(opts.paths)
  end
  local entries = {}
  for _, item in ipairs(items) do
    local ann = {}
    for _, a in ipairs(item.annotations or {}) do
      ann[#ann + 1] = a.text or ""
    end
    local base = table.concat({
      item.description or "",
      item.project or "",
      table.concat(item.tags or {}, " "),
      table.concat(ann, " "),
      item.pr_ref or "",
      item.ticket_ref or "",
      item.epic_ref or "",
      item.epic_title or "",
    }, " ")
    entries[#entries + 1] = {
      task_id = item.id,
      display = item.description or item.id,
      base = base,
      artifacts = opts.include_bodies and artifacts_for(item, files) or {},
    }
  end
  return entries
end

local function contains(hay, term)
  return hay:lower():find(term:lower(), 1, true) ~= nil
end

--- Does an entry match `term`? Returns matched, artifact_hit (set only when the hit is in a body).
function M.match(entry, term)
  if not term or term == "" then
    return true, nil
  end
  if contains(entry.base, term) then
    return true, nil
  end
  for _, art in ipairs(entry.artifacts or {}) do
    if contains(art.text, term) then
      return true, { path = art.path, kind = art.kind }
    end
  end
  return false, nil
end

--- Resolve a chosen entry + term into { task_id, artifact_hit } (FR-001f).
function M.resolve(entry, term)
  local _, hit = M.match(entry, term)
  return { task_id = entry.task_id, artifact_hit = hit }
end

-- Collect entries for the current queue + profile.
local function current_entries()
  local cfg = require("office").config()
  local ui = cfg.ui or {}
  local finder_cfg = ui.finder or {}
  local include = finder_cfg.include_artifact_bodies ~= false -- default on
  return M.build_entries(require("office.queue").all(), {
    paths = cfg.paths,
    include_bodies = include,
  })
end

-- Act on a selection: focus the task, open the artifact buffer on a body hit.
local function on_choose(entry, term)
  local res = M.resolve(entry, term)
  require("office.queue").focus(res.task_id)
  if res.artifact_hit then
    require("office.artifacts").open_path(res.artifact_hit.path)
  end
end

--- Open the finder UI (telescope if present, else vim.ui.select).
function M.open()
  local entries = current_entries()
  local ok, pickers = pcall(require, "telescope.pickers")
  if ok then
    local finders = require("telescope.finders")
    local conf = require("telescope.config").values
    local actions = require("telescope.actions")
    local action_state = require("telescope.actions.state")
    pickers
      .new({}, {
        prompt_title = "Office Queue",
        finder = finders.new_table({
          results = entries,
          entry_maker = function(e)
            return {
              value = e,
              display = e.display,
              ordinal = e.base .. " " .. table.concat(
                vim.tbl_map(function(a)
                  return a.text
                end, e.artifacts),
                " "
              ),
            }
          end,
        }),
        sorter = conf.generic_sorter({}),
        attach_mappings = function(bufnr, _)
          actions.select_default:replace(function()
            local term = action_state.get_current_line()
            local sel = action_state.get_selected_entry()
            actions.close(bufnr)
            if sel then
              on_choose(sel.value, term)
            end
          end)
          return true
        end,
      })
      :find()
  else
    local labels = vim.tbl_map(function(e)
      return e.display
    end, entries)
    vim.ui.select(labels, { prompt = "Office Queue" }, function(_, idx)
      if idx then
        on_choose(entries[idx], "")
      end
    end)
  end
end

return M
