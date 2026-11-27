-- T023: dispatch seam — one live task session (FR-008a), terminate+replace (FR-008b), and the
-- in-flight guard: a failed spawn never marks the item (FR-008). Uses in-repo fakes.
local dispatch = require("office.dispatch")
local adapters = require("office.queue.adapters")
local hosts = require("office.dispatch.hosts")
local store = require("office.state.store")

local fake_queue_mod = require("tests.fakes.queue")
local fake_host_mod = require("tests.fakes.host")

local office = require("office")

local function fresh(host_opts)
  store._doc = nil -- reset persisted state in memory
  local fq = fake_queue_mod.new({ items = { { id = "t1", description = "Fix", tags = {} } } })
  adapters.register("fake", fq)
  local fh = fake_host_mod.new(host_opts or {})
  hosts.register("fakehost", fh)
  office._config = nil
  office.setup({
    queue = { adapter = "fake" },
    agents = { review = { command = { "true" }, host = "fakehost", identity = "x" } },
    actions = { o = { agent = "review", stage_tag = "reviewing" } },
  })
  -- Prime the queue cache.
  require("office.queue").refresh(function() end)
  return fq, fh
end

local function request()
  return dispatch._resolve("o", "t1")
end

describe("dispatch.launch", function()
  it("spawns a session and marks the item in-flight", function()
    local fq = fresh()
    local ok
    dispatch.launch(request(), {}, function(res)
      ok = res
    end)
    assert.is_true(ok)
    assert.is_not_nil(require("office.state.registry").for_task("t1"))
    assert.equals("living", require("office.state.registry").for_task("t1").status)
    assert.is_true(fq._items.t1.started) -- marked in-flight
  end)

  it("holds at most one live session per task (busy without replace)", function()
    fresh()
    dispatch.launch(request(), {}, function() end)
    local second
    dispatch.launch(request(), {}, function(res, err)
      second = err or res
    end)
    assert.equals("busy", second)
  end)

  it("terminate+replace relaunches without a hard lock", function()
    local _, fh = fresh()
    dispatch.launch(request(), {}, function() end)
    local replaced
    dispatch.launch(request(), { replace = true }, function(res)
      replaced = res
    end)
    assert.is_true(replaced)
    -- Still exactly one live session.
    local reg = require("office.state.registry").snapshot_view()
    local live = 0
    for _ in pairs(reg.by_task) do
      live = live + 1
    end
    assert.equals(1, live)
  end)

  it("does NOT mark the item in-flight when spawn fails (FR-008 guard)", function()
    local fq = fresh({ spawn_fail = "boom" })
    local ok, err
    dispatch.launch(request(), {}, function(res, e)
      ok, err = res, e
    end)
    assert.is_false(ok)
    assert.equals("boom", err)
    assert.is_nil(require("office.state.registry").for_task("t1"))
    assert.is_not_true(fq._items.t1.started) -- item untouched
  end)
end)
