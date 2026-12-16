local M = {}

M._running = false
M._notif = nil

local NOTIFY_ID = "office_sync"
local MAX_LISTED = 8
local DEFAULT_TIMEOUT = 300

local function notify(msg, level, persistent, standalone)
  if standalone then
    pcall(vim.notify, msg, level or vim.log.levels.INFO, { title = "office sync" })
    return
  end
  local ok, res = pcall(vim.notify, msg, level or vim.log.levels.INFO, {
    title = "office sync",
    id = NOTIFY_ID,
    key = NOTIFY_ID,
    replace = M._notif,
    timeout = persistent and false or 8000,
  })
  if ok and res ~= nil then
    M._notif = res
  end
end

local function default_runner(spec, cb)
  local ok, err = pcall(vim.system, spec.command, {
    text = true,
    timeout = (spec.timeout or DEFAULT_TIMEOUT) * 1000,
  }, function(res)
    vim.schedule(function()
      cb(res.code, res.stderr or "", res.stdout or "")
    end)
  end)
  if not ok then
    cb(-1, tostring(err), "")
  end
end

local function default_refresh(cb)
  require("office").refresh(cb)
end

M._runner = default_runner
M._refresh = default_refresh
M._notify = notify

function M.diff(before, after)
  local seen_before, seen_after = {}, {}
  for _, it in ipairs(before or {}) do
    seen_before[it.id] = true
  end
  for _, it in ipairs(after or {}) do
    seen_after[it.id] = true
  end
  local added, removed = {}, {}
  for _, it in ipairs(after or {}) do
    if not seen_before[it.id] then
      added[#added + 1] = it
    end
  end
  for _, it in ipairs(before or {}) do
    if not seen_after[it.id] then
      removed[#removed + 1] = it
    end
  end
  return added, removed
end

function M.tail(text, n)
  local lines = {}
  for line in (text or ""):gmatch("[^\n]+") do
    if line:match("%S") then
      lines[#lines + 1] = vim.trim(line)
    end
  end
  local out = {}
  for i = math.max(1, #lines - (n or 3) + 1), #lines do
    out[#out + 1] = lines[i]
  end
  return table.concat(out, " | ")
end

local function snapshot(items)
  local out = {}
  for _, it in ipairs(items or {}) do
    out[#out + 1] = { id = it.id, description = it.description }
  end
  return out
end

local function list_lines(lines, sign, items)
  for i, it in ipairs(items) do
    if i > MAX_LISTED then
      lines[#lines + 1] = ("  %s ... and %d more"):format(sign, #items - MAX_LISTED)
      break
    end
    lines[#lines + 1] = ("  %s %s"):format(sign, it.description or it.id)
  end
end

function M.summary(added, removed, failures, queue_err)
  local lines = { ("sync done: +%d -%d"):format(#added, #removed) }
  list_lines(lines, "+", added)
  list_lines(lines, "-", removed)
  for _, f in ipairs(failures or {}) do
    local detail = f.detail ~= "" and (": " .. f.detail) or ""
    lines[#lines + 1] = ("  failed %s (exit %d)%s"):format(f.name, f.code, detail)
  end
  if queue_err then
    lines[#lines + 1] = "  queue read failed: " .. tostring(queue_err)
  end
  local level = (#(failures or {}) > 0 or queue_err) and vim.log.levels.WARN or vim.log.levels.INFO
  return table.concat(lines, "\n"), level
end

local function names_of(specs, pending)
  local out = {}
  for _, s in ipairs(specs) do
    if not pending or pending[s.name] then
      out[#out + 1] = s.name
    end
  end
  return table.concat(out, ", ")
end

function M.running()
  return M._running
end

function M.run()
  if M._running then
    M._notify("sync already running", vim.log.levels.WARN, false, true)
    return false
  end
  local specs = require("office").config().sync or {}
  if #specs == 0 then
    M._notify("no sync sources in the profile, refreshing only", vim.log.levels.INFO, false, true)
    M._refresh()
    return false
  end
  M._running = true
  M._notif = nil
  M._notify("syncing: " .. names_of(specs), vim.log.levels.INFO, true)

  M._refresh(function(before_items)
    local before = snapshot(before_items)
    local pending, left, failures = {}, #specs, {}
    for _, s in ipairs(specs) do
      pending[s.name] = true
    end
    local function finish()
      M._refresh(function(after_items, err)
        M._running = false
        local added, removed = M.diff(before, snapshot(after_items))
        M._notify(M.summary(added, removed, failures, err))
      end)
    end
    for _, s in ipairs(specs) do
      local function done(code, stderr, stdout)
        if not pending[s.name] then
          return
        end
        pending[s.name] = nil
        left = left - 1
        if code ~= 0 then
          local detail = M.tail(stderr)
          if detail == "" then
            detail = M.tail(stdout)
          end
          failures[#failures + 1] = { name = s.name, code = code, detail = detail }
        end
        if left == 0 then
          finish()
        else
          M._notify("syncing: " .. names_of(specs, pending), vim.log.levels.INFO, true)
        end
      end
      local ok, err = pcall(M._runner, s, done)
      if not ok then
        done(-1, tostring(err), "")
      end
    end
  end)
  return true
end

return M
