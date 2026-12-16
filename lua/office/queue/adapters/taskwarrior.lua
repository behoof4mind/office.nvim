-- Taskwarrior queue adapter (contracts/queue-adapter.md, research.md R2).
-- Reads via `task <filter> export` (JSON); mutates via start/modify/annotate. All through
-- vim.system argv — no shell string. Stage derivation lives here (adapter config), so the UI
-- never hardcodes tag names.
local system = require("office.util.system")

local M = { name = "taskwarrior" }

-- tag -> stage, first match wins (data-model.md QueueItem.stage).
local DEFAULT_STAGE_MAP = {
  { tag = "blocked", stage = "blocked" },
  { tag = "pr-open", stage = "pr-open" },
  { tag = "reviewing", stage = "reviewing" },
  { tag = "implementing", stage = "implementing" },
}

local function derive_stage(tags, started, stage_map)
  local set = {}
  for _, t in ipairs(tags or {}) do
    set[t] = true
  end
  for _, rule in ipairs(stage_map) do
    if set[rule.tag] then
      return rule.stage
    end
  end
  return started and "active" or "idle"
end

-- Pull a PR reference from a UDA or the first PR-looking annotation URL.
local function find_pr(task)
  if task.pr and task.pr ~= "" then
    return task.pr
  end
  if task.gitlaburl and task.gitlaburl ~= "" then
    return task.gitlaburl
  end
  for _, a in ipairs(task.annotations or {}) do
    local url = (a.description or ""):match("https?://[%w%./%-_]*pull/%d+")
    if url then
      return url
    end
  end
  return nil
end

local function find_epic(task)
  if task.jiraparent and task.jiraparent ~= "" then
    return task.jiraparent
  end
  for _, t in ipairs(task.tags or {}) do
    local key = t:match("^epic_(.+)$")
    if key then
      return (key:gsub("_", "-"))
    end
  end
  return nil
end

-- Pull a tracker ticket id from a UDA, an annotation, or the description (a JIRA-like key).
-- Checking the description lets Jira-sourced tasks ("PT-3019: ...") open with `b` even when
-- they carry no URL annotation.
local function find_ticket(task)
  if task.ticket and task.ticket ~= "" then
    return task.ticket
  end
  if task.jira and task.jira ~= "" then
    return task.jira
  end
  if task.jiraid and task.jiraid ~= "" then
    return task.jiraid
  end
  for _, a in ipairs(task.annotations or {}) do
    local key = (a.description or ""):match("%u%u+%-%d+")
    if key then
      return key
    end
  end
  -- Fallback: a leading key in the description (e.g. "PT-3019: summary").
  return (task.description or ""):match("^%s*(%u%u+%-%d+)")
end

-- `depends` is a comma-separated uuid string (older TW) or a uuid array (TW >= 2.6).
local function parse_depends(d)
  if type(d) == "table" then
    return d
  end
  local out = {}
  if type(d) == "string" and d ~= "" then
    for u in d:gmatch("[^,]+") do
      out[#out + 1] = u
    end
  end
  return out
end

--- Map a raw `task export` entry to a QueueItem (exposed for unit tests).
---@param task table
---@param stage_map table|nil
---@return table
function M.map_item(task, stage_map)
  stage_map = stage_map or DEFAULT_STAGE_MAP
  local annotations = {}
  for _, a in ipairs(task.annotations or {}) do
    annotations[#annotations + 1] = { when = a.entry, text = a.description }
  end
  local tags = task.tags or {}
  local started = task.start ~= nil and task.start ~= ""
  local stage = derive_stage(tags, started, stage_map)
  return {
    id = task.uuid,
    description = task.description,
    priority = task.priority,
    project = task.project,
    tags = tags,
    annotations = annotations,
    pr_ref = find_pr(task),
    ticket_ref = find_ticket(task),
    ticket_url = task.jiraurl,
    epic_ref = find_epic(task),
    epic_title = task.jiraparentsummary,
    depends = parse_depends(task.depends),
    stage = stage,
    in_flight = stage ~= "idle",
  }
end

local function filter_argv(opts)
  local argv = { "task" }
  if opts and opts.filter and opts.filter ~= "" then
    -- Split a filter like "status:pending project:x" into argv words.
    for word in opts.filter:gmatch("%S+") do
      argv[#argv + 1] = word
    end
  end
  argv[#argv + 1] = "export"
  return argv
end

--- List the queue (contract: list).
function M.list(opts, cb)
  system.run_json(filter_argv(opts), {}, function(ok, decoded, err)
    if not ok then
      return cb(nil, err or "taskwarrior export failed")
    end
    if type(decoded) ~= "table" then
      return cb(nil, "unexpected taskwarrior output")
    end
    local stage_map = (opts and opts.stage_map) or DEFAULT_STAGE_MAP
    local items = {}
    for _, task in ipairs(decoded) do
      items[#items + 1] = M.map_item(task, stage_map)
    end
    cb(items, nil)
  end)
end

--- Mark an item in-flight: start + stage tag + annotation (contract: mark_in_flight).
function M.mark_in_flight(id, stage_tag, note, cb)
  system.run({ "task", id, "start" }, {}, function(ok1, _, e1)
    if not ok1 then
      return cb(false, e1)
    end
    system.run({ "task", id, "modify", "+" .. stage_tag }, {}, function(ok2, _, e2)
      if not ok2 then
        return cb(false, e2)
      end
      system.run({ "task", id, "annotate", note }, {}, function(ok3, _, e3)
        cb(ok3, e3)
      end)
    end)
  end)
end

--- Write an outcome back as an annotation (contract: write_outcome).
function M.write_outcome(id, outcome, cb)
  system.run({ "task", id, "annotate", outcome }, {}, function(ok, _, e)
    cb(ok, e)
  end)
end

--- Clear a stage tag (contract: clear_stage).
function M.clear_stage(id, stage_tag, cb)
  system.run({ "task", id, "modify", "-" .. stage_tag }, {}, function(ok, _, e)
    cb(ok, e)
  end)
end

--- Mark a task done (reversible with `task undo`).
function M.done(id, cb)
  system.run({ "task", id, "done" }, {}, function(ok, _, e)
    cb(ok, e)
  end)
end

--- Undo the last Taskwarrior change (non-interactive).
function M.undo(cb)
  system.run({ "task", "rc.confirmation=off", "undo" }, {}, function(ok, _, e)
    cb(ok, e)
  end)
end

return M
