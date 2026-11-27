-- T035: reattach/reconcile (data-model.md AgentSession.status stale transition; FR-011).
-- Living sessions are reattached; host-gone sessions become stale and are KEPT (never dropped).
local store = require("office.state.store")
local registry = require("office.state.registry")
local fake_host_mod = require("tests.fakes.host")

local function reset()
  store._doc = nil
end

describe("registry.reattach", function()
  it("keeps living sessions and marks host-gone sessions stale (none dropped)", function()
    reset()
    local host = fake_host_mod.new()
    require("office.dispatch.hosts").register("fakehost", host)

    -- Two sessions: one alive, one that died with the editor.
    host.spawn({ name = "office_live", command = { "true" }, identity = "x" }, function() end)
    registry.add({
      kind = "task",
      task_id = "live",
      host = "fakehost",
      locator = { session = "office_live" },
      status = "living",
      started_at = 1,
    })
    registry.add({
      kind = "task",
      task_id = "dead",
      host = "fakehost",
      locator = { session = "office_dead" }, -- never spawned -> not alive
      status = "living",
      started_at = 1,
    })

    local done = false
    registry.reattach(require("office.dispatch.hosts"), function()
      done = true
    end)
    vim.wait(500, function()
      return done
    end)

    local view = registry.snapshot_view()
    -- Live session reattached.
    assert.is_not_nil(view.by_task.live)
    assert.equals("living", view.by_task.live.status)
    -- Dead session removed from live map...
    assert.is_nil(view.by_task.dead)
    -- ...but preserved in history as stale (FR-011: never silently dropped).
    local found_stale = false
    for _, s in ipairs(view.history) do
      if s.task_id == "dead" and s.status == "stale" then
        found_stale = true
      end
    end
    assert.is_true(found_stale)
  end)
end)

describe("registry.discover", function()
  it("adds externally-spawned office_* sessions, parsed by name", function()
    reset()
    local host = fake_host_mod.new()
    require("office.dispatch.hosts").register("fakehost", host)
    host.spawn({ name = "office_t1_security", command = {}, identity = "x" }, function() end)
    host.spawn({ name = "office_t1_scope", command = {}, identity = "x" }, function() end)
    host.spawn({ name = "office_chief", command = {}, identity = "x" }, function() end) -- excluded

    local done = false
    registry.discover(require("office.dispatch.hosts"), function()
      done = true
    end)
    vim.wait(500, function()
      return done
    end)

    local v = registry.snapshot_view()
    -- A task can hold several discovered team sessions (keyed by name, not task_id).
    assert.is_not_nil(v.by_name["office_t1_security"])
    assert.equals("t1", v.by_name["office_t1_security"].task_id)
    assert.equals("security", v.by_name["office_t1_security"].agent)
    assert.is_not_nil(v.by_name["office_t1_scope"])
    assert.is_nil(v.by_name["office_chief"]) -- the chief is not a worker
  end)
end)

describe("registry.reconcile", function()
  it("marks a live session stale when its task vanishes from the queue", function()
    reset()
    registry.add({
      kind = "task",
      task_id = "gone",
      host = "fakehost",
      locator = {},
      status = "living",
    })
    registry.reconcile({ { id = "other" } }) -- 'gone' not present
    local view = registry.snapshot_view()
    assert.is_nil(view.by_task.gone)
    local archived = false
    for _, s in ipairs(view.history) do
      if s.task_id == "gone" then
        archived = true
      end
    end
    assert.is_true(archived)
  end)
end)
