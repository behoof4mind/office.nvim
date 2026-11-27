-- tmux host adapter (contracts/host-adapter.md, research.md R1). Reference detached host.
-- tmux OWNS the process — closing/crashing Neovim never kills the agent (Constitution III).
local system = require("office.util.system")

-- attach_mode: tmux attach must run inside a terminal buffer (it's an interactive client).
local M = { name = "tmux", attach_mode = "terminal" }

--- Is tmux usable on this machine?
function M.reachable()
  return system.has_exe("tmux")
end

--- Spawn a DETACHED session running spec.command (argv). locator = { session, log }.
function M.spawn(spec, cb)
  local argv = { "tmux", "new-session", "-d", "-s", spec.name }
  if spec.cwd then
    vim.list_extend(argv, { "-c", spec.cwd })
  end
  vim.list_extend(argv, spec.command) -- trailing argv is the command tmux runs
  system.run(argv, {}, function(ok, _, err)
    if not ok then
      return cb(nil, err or "tmux new-session failed")
    end
    local locator = { session = spec.name, log = spec.log }
    if spec.log then
      -- Continuous capture to a log file (tmux runs this via its own shell, not ours).
      system.run(
        { "tmux", "pipe-pane", "-t", spec.name, "-o", "cat >> " .. spec.log },
        {},
        function() end
      )
    end
    cb(locator, nil)
  end)
end

--- Liveness — source of truth for living-vs-stale (FR-011).
function M.is_alive(locator, cb)
  system.run({ "tmux", "has-session", "-t", locator.session }, { quiet = true }, function(ok)
    cb(ok, nil)
  end)
end

--- Snapshot current pane output.
function M.capture(locator, cb)
  system.run({ "tmux", "capture-pane", "-p", "-t", locator.session }, {}, function(ok, stdout, err)
    if ok then
      cb(stdout, nil)
    else
      cb(nil, err or "capture failed")
    end
  end)
end

--- argv to attach in an in-editor terminal (viewing only; tmux still owns it).
function M.attach_cmd(locator)
  return { "tmux", "attach", "-t", locator.session }
end

--- Discover office_* sessions on this host (chief/terminal-spawned). cb(list of {name, locator}).
function M.discover(cb)
  system.run(
    { "tmux", "list-sessions", "-F", "#{session_name}" },
    { quiet = true },
    function(ok, stdout)
      local out = {}
      if ok then
        for name in (stdout or ""):gmatch("[^\n]+") do
          if name:match("^office_") and name ~= "office_chief" then
            out[#out + 1] = { name = name, locator = { session = name } }
          end
        end
      end
      cb(out)
    end
  )
end

--- Terminate the session (operator replace / cleanup).
function M.kill(locator, cb)
  system.run({ "tmux", "kill-session", "-t", locator.session }, {}, function(ok, _, err)
    cb(ok, err)
  end)
end

return M
