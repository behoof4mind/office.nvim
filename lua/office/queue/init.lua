-- Queue manager: reads via the profile's adapter, caches items, filters/searches, and
-- surfaces adapter errors (never a silent blank list). Data layer only — the UI reads from here.
local adapters = require("office.queue.adapters")
local store = require("office.state.store")

local M = {}

M._items = {} -- last successful read
M._error = nil -- last adapter error, or nil
M._focused = nil -- focused task id

local function adapter_and_opts()
  local cfg = require("office").config()
  local adapter = adapters.get(cfg.queue.adapter)
  return adapter, cfg.queue.opts or {}
end

-- Resolve dependency relationships across the item set: a task is BLOCKED while any task it
-- depends on is still in the queue (i.e. not done). Mirrors Taskwarrior's +BLOCKED.
local function resolve_dependencies(items)
  local by_id = {}
  for _, it in ipairs(items) do
    by_id[it.id] = it
    it.blocked_by, it.blocks = {}, {}
  end
  for _, it in ipairs(items) do
    for _, dep in ipairs(it.depends or {}) do
      if by_id[dep] then -- dependency still pending -> blocks this task
        it.blocked_by[#it.blocked_by + 1] = dep
        by_id[dep].blocks[#by_id[dep].blocks + 1] = it.id
      end
    end
  end
  for _, it in ipairs(items) do
    it.blocked = #it.blocked_by > 0
    if it.blocked then
      it.stage = "blocked" -- dependency-blocked takes priority over other stages
      it.in_flight = true
    end
  end
  return items
end

M._resolve_dependencies = resolve_dependencies -- exposed for tests

--- Re-read the queue. cb(items, err) when done.
function M.refresh(cb)
  local adapter, opts = adapter_and_opts()
  adapter.list(opts, function(items, err)
    if err then
      M._error = err
      -- Keep the last good items visible but flag the error.
    else
      M._error = nil
      M._items = resolve_dependencies(items or {})
    end
    store.snapshot()
    if cb then
      cb(M._items, M._error)
    end
  end)
end

--- Current filter string (nil = none).
function M.filter()
  return store.doc().view.filter
end

--- Set the filter/search term and persist it.
function M.set_filter(term)
  store.doc().view.filter = (term ~= "" and term) or nil
  store.snapshot()
end

local function matches(item, term)
  if not term or term == "" then
    return true
  end
  term = term:lower()
  local hay = table
    .concat({
      item.description or "",
      item.project or "",
      table.concat(item.tags or {}, " "),
    }, " ")
    :lower()
  return hay:find(term, 1, true) ~= nil
end

--- Items after applying the active filter.
function M.items()
  local term = M.filter()
  local out = {}
  for _, it in ipairs(M._items) do
    if matches(it, term) then
      out[#out + 1] = it
    end
  end
  return out
end

--- All cached items (unfiltered), for the finder.
function M.all()
  return M._items
end

function M.error()
  return M._error
end

function M.get(id)
  for _, it in ipairs(M._items) do
    if it.id == id then
      return it
    end
  end
  return nil
end

--- Focus a task: persist it and open its detail board (FR-001f / T057).
function M.focus(id)
  M._focused = id
  store.doc().view.focused_task = id
  store.snapshot()
  pcall(function()
    require("office.ui.office").focus(id)
  end)
end

function M.focused()
  return M._focused or store.doc().view.focused_task
end

-- Adapter mutation proxies (used by dispatch). Each refreshes the cache afterwards.
function M.mark_in_flight(id, stage_tag, note, cb)
  local adapter = select(1, adapter_and_opts())
  adapter.mark_in_flight(id, stage_tag, note, function(ok, err)
    M.refresh(function()
      if cb then
        cb(ok, err)
      end
    end)
  end)
end

function M.write_outcome(id, outcome, cb)
  local adapter = select(1, adapter_and_opts())
  adapter.write_outcome(id, outcome, function(ok, err)
    M.refresh(function()
      if cb then
        cb(ok, err)
      end
    end)
  end)
end

function M.clear_stage(id, stage_tag, cb)
  local adapter = select(1, adapter_and_opts())
  adapter.clear_stage(id, stage_tag, function(ok, err)
    M.refresh(function()
      if cb then
        cb(ok, err)
      end
    end)
  end)
end

--- Mark a task done (drops out of the pending queue on refresh).
function M.done(id, cb)
  local adapter = select(1, adapter_and_opts())
  if not adapter.done then
    return cb and cb(false, "adapter has no 'done'")
  end
  adapter.done(id, function(ok, err)
    M.refresh(function()
      if cb then
        cb(ok, err)
      end
    end)
  end)
end

--- Undo the last queue change (reverts the last Taskwarrior command).
function M.undo(cb)
  local adapter = select(1, adapter_and_opts())
  if not adapter.undo then
    return cb and cb(false, "adapter has no 'undo'")
  end
  adapter.undo(function(ok, err)
    M.refresh(function()
      if cb then
        cb(ok, err)
      end
    end)
  end)
end

return M
