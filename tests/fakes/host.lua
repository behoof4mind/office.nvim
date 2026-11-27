-- Fake host adapter honoring contracts/host-adapter.md. In-memory, deterministic.
-- Lets tests simulate detached sessions, kill them, or simulate death-with-editor.
local M = {}

function M.new(opts)
  opts = opts or {}
  local sessions = {} -- name -> { command, identity, log, alive }
  local spawn_fail = opts.spawn_fail

  return {
    name = "fake",
    _sessions = sessions, -- exposed for assertions

    spawn = function(spec, cb)
      if spawn_fail then
        return cb(nil, spawn_fail)
      end
      sessions[spec.name] = {
        command = spec.command,
        identity = spec.identity,
        log = spec.log,
        allowed_tools = spec.allowed_tools, -- set for watcher spawns
        alive = true,
      }
      cb({ session = spec.name, log = spec.log }, nil)
    end,

    is_alive = function(locator, cb)
      local s = sessions[locator.session]
      cb(s ~= nil and s.alive == true, nil)
    end,

    capture = function(locator, cb)
      local s = sessions[locator.session]
      cb(s and ("[fake output for " .. locator.session .. "]") or nil, s and nil or "gone")
    end,

    attach_cmd = function(locator)
      return { "true", locator.session }
    end,

    kill = function(locator, cb)
      local s = sessions[locator.session]
      if s then
        s.alive = false
      end
      cb(true, nil)
    end,

    discover = function(cb)
      local out = {}
      for name in pairs(sessions) do
        if name:match("^office_") and name ~= "office_chief" then
          out[#out + 1] = { name = name, locator = { session = name } }
        end
      end
      cb(out)
    end,

    -- test helpers
    _die = function(name) -- simulate a session that died with the editor
      sessions[name] = nil
    end,
  }
end

return M
