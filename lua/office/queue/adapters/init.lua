-- Queue adapter registry (contracts/queue-adapter.md). The queue manager speaks only the
-- adapter interface, so new sources drop in here without touching callers.
local M = {}

local registry = {}

--- Register a queue adapter under a name.
function M.register(name, adapter)
  registry[name] = adapter
end

--- Get a registered adapter (or nil).
function M.get(name)
  return registry[name]
end

--- Set of registered names, for profile validation.
function M.names()
  local out = {}
  for name in pairs(registry) do
    out[name] = true
  end
  return out
end

-- Built-in adapters.
M.register("taskwarrior", require("office.queue.adapters.taskwarrior"))

return M
