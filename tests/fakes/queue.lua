-- Fake queue adapter honoring contracts/queue-adapter.md. Deterministic, in-memory.
-- Usage: local fake = require("tests.fakes.queue").new({ items = {...} })
local M = {}

-- Derive stage/in_flight the same way a real adapter would, from tags + started.
local STAGE_BY_TAG = {
  blocked = "blocked",
  ["pr-open"] = "pr-open",
  reviewing = "reviewing",
  implementing = "implementing",
}

local function derive(item)
  local stage = "idle"
  for _, tag in ipairs(item.tags or {}) do
    if STAGE_BY_TAG[tag] then
      stage = STAGE_BY_TAG[tag]
      break
    end
  end
  if stage == "idle" and item.started then
    stage = "active"
  end
  item.stage = stage
  item.in_flight = stage ~= "idle"
  return item
end

function M.new(opts)
  opts = opts or {}
  local items = {}
  for _, it in ipairs(opts.items or {}) do
    items[it.id] = vim.deepcopy(it)
  end
  local fail = opts.fail -- when set, list() returns this error

  local function find(id)
    return items[id]
  end

  return {
    name = "fake",
    _items = items, -- exposed for assertions

    list = function(_, cb)
      if fail then
        return cb(nil, fail)
      end
      local out = {}
      for _, it in pairs(items) do
        out[#out + 1] = derive(vim.deepcopy(it))
      end
      table.sort(out, function(a, b)
        return a.id < b.id
      end)
      cb(out, nil)
    end,

    mark_in_flight = function(id, stage_tag, note, cb)
      local it = find(id)
      if not it then
        return cb(false, "no such task: " .. id)
      end
      it.started = true
      it.tags = it.tags or {}
      it.tags[#it.tags + 1] = stage_tag
      it.annotations = it.annotations or {}
      it.annotations[#it.annotations + 1] = { when = 0, text = note }
      cb(true, nil)
    end,

    write_outcome = function(id, outcome, cb)
      local it = find(id)
      if not it then
        return cb(false, "no such task: " .. id)
      end
      it.annotations = it.annotations or {}
      it.annotations[#it.annotations + 1] = { when = 0, text = outcome }
      cb(true, nil)
    end,

    clear_stage = function(id, stage_tag, cb)
      local it = find(id)
      if not it then
        return cb(false, "no such task: " .. id)
      end
      local kept = {}
      for _, tag in ipairs(it.tags or {}) do
        if tag ~= stage_tag then
          kept[#kept + 1] = tag
        end
      end
      it.tags = kept
      cb(true, nil)
    end,
  }
end

return M
