-- wezterm host adapter (contracts/host-adapter.md, research.md R1). Second host.
-- NOTE: `wezterm cli` flags vary by version — verify against the installed wezterm.
local system = require("office.util.system")

-- attach_mode: wezterm "attach" just focuses an existing GUI pane — a one-shot command, not
-- something to host inside a terminal buffer.
local M = { name = "wezterm", attach_mode = "oneshot" }

function M.reachable()
  return system.has_exe("wezterm")
end

--- Spawn a detached pane. locator = { pane = <pane_id> }.
function M.spawn(spec, cb)
  local argv = { "wezterm", "cli", "spawn" }
  if spec.cwd then
    vim.list_extend(argv, { "--cwd", spec.cwd })
  end
  argv[#argv + 1] = "--"
  vim.list_extend(argv, spec.command)
  system.run(argv, {}, function(ok, stdout, err)
    if not ok then
      return cb(nil, err or "wezterm spawn failed")
    end
    local pane = (stdout or ""):gsub("%s+$", "")
    -- Give the tab a meaningful name instead of "fish".
    if spec.title and spec.title ~= "" then
      system.run(
        { "wezterm", "cli", "set-tab-title", "--pane-id", pane, spec.title },
        {},
        function() end
      )
    end
    cb({ pane = pane, log = spec.log }, nil)
  end)
end

function M.is_alive(locator, cb)
  system.run(
    { "wezterm", "cli", "list", "--format", "json" },
    { quiet = true },
    function(ok, stdout)
      if not ok then
        return cb(false, nil)
      end
      local decoded_ok, panes = pcall(vim.json.decode, stdout)
      if not decoded_ok or type(panes) ~= "table" then
        return cb(false, nil)
      end
      for _, p in ipairs(panes) do
        if tostring(p.pane_id) == tostring(locator.pane) then
          return cb(true, nil)
        end
      end
      cb(false, nil)
    end
  )
end

function M.capture(locator, cb)
  system.run(
    { "wezterm", "cli", "get-text", "--pane-id", tostring(locator.pane) },
    {},
    function(ok, stdout, err)
      cb(ok and stdout or nil, ok and nil or err)
    end
  )
end

function M.attach_cmd(locator)
  return { "wezterm", "cli", "activate-pane", "--pane-id", tostring(locator.pane) }
end

function M.kill(locator, cb)
  system.run(
    { "wezterm", "cli", "kill-pane", "--pane-id", tostring(locator.pane) },
    {},
    function(ok, _, err)
      cb(ok, err)
    end
  )
end

return M
