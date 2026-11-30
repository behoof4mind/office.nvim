-- :checkhealth office — verifies Neovim version, building-block plugins, the profile, and
-- (when configured) that each host adapter is reachable. Completed in T051.
local M = {}

local OPTIONAL_PLUGINS = {
  { mod = "telescope", why = "queue finder" },
  { mod = "octo", why = "PR threads" },
  { mod = "diffview", why = "PR diffs" },
  { mod = "toggleterm", why = "attach terminal" },
  { mod = "which-key", why = "hotkey hints" },
  { mod = "plenary", why = "async + tests" },
}

local function start(title)
  (vim.health.start or vim.health.report_start)(title)
end
local function ok(msg)
  (vim.health.ok or vim.health.report_ok)(msg)
end
local function warn(msg)
  (vim.health.warn or vim.health.report_warn)(msg)
end
local function err(msg)
  (vim.health.error or vim.health.report_error)(msg)
end

function M.check()
  start("office.nvim: runtime")
  if vim.fn.has("nvim-0.10") == 1 then
    ok("Neovim >= 0.10")
  else
    err("Neovim >= 0.10 required (needs vim.system / vim.uv)")
  end

  start("office.nvim: building-block plugins")
  for _, p in ipairs(OPTIONAL_PLUGINS) do
    if pcall(require, p.mod) then
      ok(p.mod .. " present (" .. p.why .. ")")
    else
      warn(p.mod .. " not found — " .. p.why .. " unavailable")
    end
  end

  start("office.nvim: profile")
  local office = require("office")
  local cfg_ok, cfg = pcall(office.config)
  if not cfg_ok then
    warn("not configured yet — call require('office').setup{ ... }")
    return
  end
  ok("profile validated")

  -- Queue backend dependency (the taskwarrior adapter needs the `task` binary).
  if (cfg.queue or {}).adapter == "taskwarrior" then
    if vim.fn.executable("task") == 1 then
      ok("taskwarrior `task` on PATH")
    else
      err("`task` (Taskwarrior) not found on PATH — the taskwarrior queue adapter needs it")
    end
  end

  -- Host reachability (T051): check each host adapter named by any agent/watcher.
  start("office.nvim: hosts")
  local hosts = require("office.dispatch.hosts")
  local seen = {}
  local function check_host(name)
    if seen[name] then
      return
    end
    seen[name] = true
    local adapter = hosts.get(name)
    if not adapter then
      err("host '" .. name .. "' is not registered")
    elseif adapter.reachable == nil or adapter.reachable() then
      ok("host '" .. name .. "' reachable")
    else
      err("host '" .. name .. "' not reachable (binary on PATH?)")
    end
  end
  for _, a in pairs(cfg.agents or {}) do
    check_host(a.host)
  end
  for _, w in pairs(cfg.watchers or {}) do
    check_host(w.host)
  end
end

return M
