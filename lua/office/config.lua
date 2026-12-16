-- Office profile validation (data-model.md: OfficeProfile/Agent/Action/Watcher/Trigger/UiConfig).
-- Constitution II/V/FR-016/FR-017: every specific comes from the profile; a missing required
-- field is a loud error naming the field — NEVER a silently substituted company default.
local M = {}

-- Raised by validate(); carries the offending field path.
local function err(field, reason)
  error(("office: invalid profile — %s %s"):format(field, reason), 0)
end

local function want(tbl, key, path, kind)
  local v = tbl[key]
  if v == nil then
    err(path .. "." .. key, "is required (no default is assumed)")
  end
  if kind and type(v) ~= kind then
    err(path .. "." .. key, "must be a " .. kind .. ", got " .. type(v))
  end
  return v
end

local function want_nonempty_list(tbl, key, path)
  local v = want(tbl, key, path, "table")
  if #v == 0 then
    err(path .. "." .. key, "must be a non-empty list")
  end
  return v
end

local KNOWN_PANES = { list = true, board = true, sessions = true }

local function validate_ui(ui)
  if ui == nil then
    return
  end
  if type(ui) ~= "table" then
    err("ui", "must be a table")
  end
  if ui.session_tabs ~= nil and type(ui.session_tabs) ~= "boolean" then
    err("ui.session_tabs", "must be a boolean")
  end
  if ui.group_by ~= nil and ui.group_by ~= "epic" then
    err("ui.group_by", 'must be "epic" or nil')
  end
  if ui.panes ~= nil then
    for _, p in ipairs(ui.panes) do
      if not KNOWN_PANES[p] then
        err("ui.panes", "has unknown pane '" .. tostring(p) .. "' (known: list/board/sessions)")
      end
    end
  end
end

local function validate_agent(name, agent, host_names)
  local path = "agents." .. name
  if type(agent) ~= "table" then
    err(path, "must be a table")
  end
  local cmd = want(agent, "command", path, "table")
  if #cmd == 0 then
    err(path .. ".command", "must be a non-empty argv list")
  end
  local host = want(agent, "host", path, "string")
  want(agent, "identity", path, "string")
  if host_names and not host_names[host] then
    err(path .. ".host", "names unregistered host '" .. host .. "'")
  end
end

local function validate_watcher(name, w, host_names)
  local path = "watchers." .. name
  if type(w) ~= "table" then
    err(path, "must be a table")
  end
  -- `command` is optional: when omitted the plugin builds a self-looping claude for the watcher.
  if w.command ~= nil and (type(w.command) ~= "table" or #w.command == 0) then
    err(path .. ".command", "must be a non-empty argv list")
  end
  local host = want(w, "host", path, "string")
  want(w, "identity", path, "string")
  want(w, "cadence", path, "string")
  want_nonempty_list(w, "sources", path)
  want_nonempty_list(w, "triggers", path)
  want_nonempty_list(w, "allowed_tools", path)
  if host_names and not host_names[host] then
    err(path .. ".host", "names unregistered host '" .. host .. "'")
  end
  for i, trig in ipairs(w.triggers) do
    local tp = path .. ".triggers[" .. i .. "]"
    want(trig, "match", tp, "table")
    want(trig, "on_match", tp, "table")
  end
end

local function validate_sync(sync)
  if sync == nil then
    return
  end
  if type(sync) ~= "table" then
    err("sync", "must be a list")
  end
  local names = {}
  for i, s in ipairs(sync) do
    local path = "sync[" .. i .. "]"
    if type(s) ~= "table" then
      err(path, "must be a table")
    end
    local name = want(s, "name", path, "string")
    if names[name] then
      err(path .. ".name", "duplicates '" .. name .. "'")
    end
    names[name] = true
    local cmd = want(s, "command", path, "table")
    if #cmd == 0 then
      err(path .. ".command", "must be a non-empty argv list")
    end
    if s.timeout ~= nil and (type(s.timeout) ~= "number" or s.timeout <= 0) then
      err(path .. ".timeout", "must be a positive number of seconds")
    end
  end
end

--- Validate (and lightly normalize) a profile.
---@param profile table
---@param registries table|nil  { hosts = { name=true }, queues = { name=true } } for cross-checks
---@return table validated
function M.validate(profile, registries)
  registries = registries or {}
  if type(profile) ~= "table" then
    err("<profile>", "must be a table")
  end

  -- queue
  local queue = want(profile, "queue", "<profile>", "table")
  local adapter = want(queue, "adapter", "queue", "string")
  if registries.queues and not registries.queues[adapter] then
    local avail = table.concat(vim.tbl_keys(registries.queues), ", ")
    err(
      "queue.adapter",
      "names unregistered adapter '" .. adapter .. "' (available: " .. avail .. ")"
    )
  end

  -- agents
  local agents = want(profile, "agents", "<profile>", "table")
  if vim.tbl_isempty(agents) then
    err("agents", "must define at least one agent")
  end
  for name, agent in pairs(agents) do
    validate_agent(name, agent, registries.hosts)
  end

  -- actions
  local actions = want(profile, "actions", "<profile>", "table")
  for key, action in pairs(actions) do
    local path = "actions." .. key
    if type(action) ~= "table" then
      err(path, "must be a table")
    end
    local agent = want(action, "agent", path, "string")
    want(action, "stage_tag", path, "string")
    if not agents[agent] then
      err(path .. ".agent", "references unknown agent '" .. agent .. "'")
    end
  end

  -- watchers (optional)
  if profile.watchers ~= nil then
    if type(profile.watchers) ~= "table" then
      err("watchers", "must be a table")
    end
    for name, w in pairs(profile.watchers) do
      validate_watcher(name, w, registries.hosts)
    end
  end

  validate_sync(profile.sync)
  validate_ui(profile.ui)

  return profile
end

return M
