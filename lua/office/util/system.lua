-- Async shell-out wrapper (research.md R7 / Constitution VII).
-- argv ARRAYS ONLY — never a shell string, so no fish/bash assumption and no quoting bugs.
-- Non-zero exit surfaces a user-facing error via the logger; callers get (ok, stdout, stderr).
local log = require("office.log")

local M = {}

--- Run a command asynchronously.
---@param argv string[]              argv, e.g. { "task", "export" }
---@param opts table|nil             { cwd=, env=, stdin= }
---@param cb fun(ok: boolean, stdout: string, stderr: string)
function M.run(argv, opts, cb)
  opts = opts or {}
  if type(argv) ~= "table" or #argv == 0 then
    log.error("system.run called without an argv array")
    return cb(false, "", "invalid argv")
  end

  local sys_opts = { text = true }
  if opts.cwd then
    sys_opts.cwd = opts.cwd
  end
  if opts.env then
    sys_opts.env = opts.env
  end
  if opts.stdin then
    sys_opts.stdin = opts.stdin
  end

  local ok, err = pcall(function()
    vim.system(argv, sys_opts, function(res)
      local success = res.code == 0
      -- opts.quiet: for liveness probes (tmux has-session / list-sessions) a non-zero exit is
      -- normal (no session / no server) — don't surface it as an error.
      if not success and not opts.quiet then
        log.error(
          ("`%s` exited %d: %s"):format(argv[1], res.code, (res.stderr or ""):gsub("%s+$", ""))
        )
      end
      -- Hop back to the main loop; callers touch buffers/UI.
      vim.schedule(function()
        cb(success, res.stdout or "", res.stderr or "")
      end)
    end)
  end)

  if not ok then
    log.error(("failed to spawn `%s`: %s"):format(argv[1], tostring(err)))
    cb(false, "", tostring(err))
  end
end

--- Convenience: run and parse stdout as JSON. cb(ok, decoded|nil, err).
---@param argv string[]
---@param opts table|nil
---@param cb fun(ok: boolean, decoded: any, err: string|nil)
function M.run_json(argv, opts, cb)
  M.run(argv, opts, function(ok, stdout, stderr)
    if not ok then
      return cb(false, nil, stderr)
    end
    local decoded_ok, decoded = pcall(vim.json.decode, stdout)
    if not decoded_ok then
      log.error(("could not parse JSON from `%s`"):format(argv[1]))
      return cb(false, nil, "json decode failed")
    end
    cb(true, decoded, nil)
  end)
end

--- Is an executable on PATH?
---@param name string
---@return boolean
function M.has_exe(name)
  return vim.fn.executable(name) == 1
end

return M
