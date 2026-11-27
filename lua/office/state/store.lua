-- Persistent state store (FR-010). Atomic snapshot/load to
-- stdpath('state')/office.nvim/state.json via temp-file + rename. Snapshots are debounced so
-- "persist on every event" is cheap; unknown fields are preserved for forward-compat.
local log = require("office.log")

local M = {}

local SCHEMA_VERSION = 1
local DEBOUNCE_MS = 150

local function dir()
  -- OFFICE_STATE_DIR lets tests point state at a temp dir (no real-state pollution).
  local override = os.getenv("OFFICE_STATE_DIR")
  if override and override ~= "" then
    return override
  end
  return vim.fs.joinpath(vim.fn.stdpath("state"), "office.nvim")
end

local function path()
  return vim.fs.joinpath(dir(), "state.json")
end

-- In-memory document. Unknown keys read from disk are kept here and re-written.
M._doc = nil
M._timer = nil

local function default_doc()
  return {
    version = SCHEMA_VERSION,
    updated_at = 0,
    view = { filter = nil, focused_task = nil, open_artifacts = {} },
    registry = { by_task = {}, by_watcher = {}, history = {} },
  }
end

--- Load state from disk (or defaults). Preserves unknown fields.
---@return table doc
function M.load()
  local p = path()
  local fd = io.open(p, "r")
  if not fd then
    M._doc = default_doc()
    return M._doc
  end
  local raw = fd:read("*a")
  fd:close()
  local ok, decoded = pcall(vim.json.decode, raw)
  if not ok or type(decoded) ~= "table" then
    log.warn("state.json unreadable; starting fresh (old file left in place)")
    M._doc = default_doc()
    return M._doc
  end
  -- Migrate forward without crashing on an older readable file.
  decoded.version = decoded.version or SCHEMA_VERSION
  decoded.view = decoded.view or { open_artifacts = {} }
  decoded.registry = decoded.registry or {}
  decoded.registry.by_task = decoded.registry.by_task or {}
  decoded.registry.by_watcher = decoded.registry.by_watcher or {}
  decoded.registry.history = decoded.registry.history or {}
  M._doc = decoded
  return M._doc
end

--- Current in-memory doc (loading on first use).
function M.doc()
  if not M._doc then
    M.load()
  end
  return M._doc
end

local function write_now()
  local doc = M.doc()
  doc.updated_at = os.time()
  doc.version = SCHEMA_VERSION
  vim.fn.mkdir(dir(), "p")

  local encoded = vim.json.encode(doc)
  local tmp = path() .. ".tmp"
  local fd, oerr = io.open(tmp, "w")
  if not fd then
    log.error("cannot open state temp file: " .. tostring(oerr))
    return
  end
  fd:write(encoded)
  fd:flush()
  fd:close()

  -- Atomic replace — a crash mid-write never leaves a torn state.json.
  local ok = (vim.uv or vim.loop).fs_rename(tmp, path())
  if not ok then
    log.error("could not rename state temp file into place")
  end
end

--- Snapshot current state to disk, debounced to coalesce bursts (FR-010).
function M.snapshot()
  if not M._timer then
    M._timer = (vim.uv or vim.loop).new_timer()
  end
  M._timer:stop()
  M._timer:start(DEBOUNCE_MS, 0, function()
    vim.schedule(write_now)
  end)
end

--- Force an immediate synchronous write (e.g. on VimLeave).
function M.flush()
  if M._timer then
    M._timer:stop()
  end
  write_now()
end

return M
