-- Host adapter registry (contracts/host-adapter.md). The dispatch seam speaks only this
-- interface; the host OWNS the agent process, Neovim never does (Constitution III).
local M = {}

local registry = {}

function M.register(name, adapter)
  registry[name] = adapter
end

function M.get(name)
  return registry[name]
end

function M.names()
  local out = {}
  for name in pairs(registry) do
    out[name] = true
  end
  return out
end

-- Built-in host adapters.
M.register("tmux", require("office.dispatch.hosts.tmux"))
M.register("wezterm", require("office.dispatch.hosts.wezterm"))

return M
