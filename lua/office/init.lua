-- office.nvim public API (contracts/public-api.md).
-- Thin wrapper: validate the profile, load persisted state, and delegate to the UI / dispatch
-- / watcher layers. No company specifics live here — everything comes from the profile.
local M = {}

M._config = nil

local function require_setup()
  if not M._config then
    error("office: not configured — call require('office').setup{ ... } first", 0)
  end
  return M._config
end

--- Configure the office from a profile table.
---@param profile table  see contracts/office-profile.md
function M.setup(profile)
  local config = require("office.config")
  local store = require("office.state.store")

  -- Cross-check adapter/host names against what is actually registered.
  local registries = {
    hosts = require("office.dispatch.hosts").names(),
    queues = require("office.queue.adapters").names(),
  }
  M._config = config.validate(profile, registries)

  store.load()

  local grp = vim.api.nvim_create_augroup("office.nvim", { clear = true })
  vim.api.nvim_create_autocmd("VimLeavePre", {
    group = grp,
    callback = function()
      store.flush()
    end,
  })

  -- Recover detached sessions from the previous run (US3). Best-effort.
  pcall(function()
    require("office.state.registry").recover()
  end)

  -- Start any autostart watchers (FR-021). Best-effort.
  pcall(function()
    require("office.watchers").autostart()
  end)

  return M
end

--- The validated config (errors if setup not called).
function M.config()
  return require_setup()
end

function M.open()
  require_setup()
  require("office.ui.office").open()
end

function M.toggle()
  require_setup()
  require("office.ui.office").toggle()
end

function M.find()
  require_setup()
  require("office.ui.finder").open()
end

function M.refresh(cb)
  require_setup()
  local queue = require("office.queue")
  queue.refresh(function(items, err)
    local registry = require("office.state.registry")
    local hosts = require("office.dispatch.hosts")
    -- Re-check host liveness (dead -> stale), discover externally-spawned sessions, reconcile.
    pcall(function()
      registry.reattach(hosts, function()
        registry.discover(hosts, function()
          pcall(function()
            registry.reconcile(items)
          end)
          require("office.ui.office").render()
        end)
      end)
    end)
    if cb then
      cb(items, err)
    end
  end)
end

--- Run the profile's sync commands, then refresh and report what changed in the queue.
function M.sync()
  require_setup()
  return require("office.sync").run()
end

--- Run a profile action on the currently focused queue item.
---@param action_key string
function M.act(action_key)
  require_setup()
  require("office.dispatch").act(action_key)
end

--- Toggle the chief float (persistent orchestrator session).
function M.chief()
  require_setup()
  require("office.chief").toggle()
end

-- Watcher controls (FR-025).
M.watchers = {
  start = function(name)
    require_setup()
    require("office.watchers").start(name)
  end,
  stop = function(name)
    require_setup()
    require("office.watchers").stop(name)
  end,
  restart = function(name)
    require_setup()
    require("office.watchers").restart(name)
  end,
  toggle = function(name)
    require_setup()
    require("office.watchers").toggle(name)
  end,
  inspect = function(name)
    require_setup()
    require("office.watchers").inspect(name)
  end,
  -- Fleet controls: act on every watcher in the profile at once (:Office watch <action>).
  start_all = function()
    require_setup()
    require("office.watchers").start_all()
  end,
  stop_all = function()
    require_setup()
    require("office.watchers").stop_all()
  end,
  restart_all = function()
    require_setup()
    require("office.watchers").restart_all()
  end,
  toggle_all = function()
    require_setup()
    require("office.watchers").toggle_all()
  end,
}

return M
