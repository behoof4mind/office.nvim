-- Internal leveled logger. Keeps a ring buffer for :checkhealth and surfaces errors to the
-- user via vim.notify. Debug output is opt-in (set vim.g.office_debug = true).
local M = {}

local LEVELS = { debug = 1, info = 2, warn = 3, error = 4 }
local RING_MAX = 200

M._ring = {}

local function push(level, msg)
  M._ring[#M._ring + 1] = { level = level, msg = msg }
  if #M._ring > RING_MAX then
    table.remove(M._ring, 1)
  end
end

local function emit(level, msg)
  push(level, msg)
  local lvl = LEVELS[level]
  if level == "debug" and not vim.g.office_debug then
    return
  end
  local notify_level = ({
    debug = vim.log.levels.DEBUG,
    info = vim.log.levels.INFO,
    warn = vim.log.levels.WARN,
    error = vim.log.levels.ERROR,
  })[level]
  if lvl >= LEVELS.warn or level == "debug" then
    vim.schedule(function()
      vim.notify("[office] " .. msg, notify_level)
    end)
  end
end

function M.debug(msg)
  emit("debug", msg)
end
function M.info(msg)
  emit("info", msg)
end
function M.warn(msg)
  emit("warn", msg)
end
function M.error(msg)
  emit("error", msg)
end

--- Recent log lines (for health).
function M.recent(n)
  n = n or 20
  local out = {}
  for i = math.max(1, #M._ring - n + 1), #M._ring do
    out[#out + 1] = M._ring[i]
  end
  return out
end

return M
