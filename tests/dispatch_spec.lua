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

describe("dispatch session tabs", function()
  local system = require("office.util.system")
  local real_run = system.run
  local calls, panes

  local function setup_tabs()
    fresh()
    office._config = nil
    office.setup({
      queue = { adapter = "fake" },
      agents = { review = { command = { "true" }, host = "fakehost", identity = "x" } },
      actions = { o = { agent = "review", stage_tag = "reviewing", desc = "Review" } },
      ui = { session_tabs = true, terminal_spawn = { "wezterm", "cli", "spawn", "--" } },
    })
    require("office.queue").refresh(function() end)
    calls, panes = {}, {}
    system.run = function(argv, _, cb)
      calls[#calls + 1] = argv
      if argv[3] == "spawn" then
        panes[#panes + 1] = { pane_id = 42, tab_id = 7 }
        return cb(true, "42\n", "")
      end
      if argv[3] == "list" then
        return cb(true, vim.json.encode(panes), "")
      end
      cb(true, "", "")
    end
  end

  local function count(verb)
    local n = 0
    for _, argv in ipairs(calls) do
      if argv[3] == verb then
        n = n + 1
      end
    end
    return n
  end

  after_each(function()
    system.run = real_run
  end)

  it("titles a tab with the action desc and task description", function()
    setup_tabs()
    assert.equals("Review: Fix", dispatch._session_title({ action = "o", task_id = "t1" }))
    assert.equals("Review: Fix", dispatch._session_title({ agent = "o", task_id = "t1" }))
  end)

  it("opens a named tab on launch and reuses it on attach", function()
    setup_tabs()
    dispatch.act("o", "t1")
    assert.equals(1, count("spawn"))
    assert.equals(1, count("set-tab-title"))
    local sess = require("office.state.registry").for_task("t1")
    assert.equals("42", sess.tab_pane)
    dispatch.attach("t1")
    assert.equals(1, count("spawn"))
    assert.is_true(count("activate-tab") >= 2)
  end)

  it("opens a new tab when the old one was closed", function()
    setup_tabs()
    dispatch.act("o", "t1")
    panes = {}
    dispatch.attach("t1")
    assert.equals(2, count("spawn"))
  end)
end)

describe("dispatch prompt placeholders", function()
  it("fills placeholders that contain underscores", function()
    store._doc = nil
    adapters.register(
      "fake",
      fake_queue_mod.new({
        items = { { id = "t2", description = "Do it", tags = {}, ticket_ref = "PRJ-1", pr_ref = "!7" } },
      })
    )
    hosts.register("fakehost", fake_host_mod.new({}))
    office._config = nil
    office.setup({
      queue = { adapter = "fake" },
      agents = { impl = { command = { "claude", "{prompt}" }, host = "fakehost", identity = "x" } },
      actions = { i = { agent = "impl", stage_tag = "implementing", prompt = "{id} {ticket_ref} {pr_ref} {description}" } },
    })
    require("office.queue").refresh(function() end)
    local req = dispatch._resolve("i", "t2")
    assert.same({ "claude", "t2 PRJ-1 !7 Do it" }, req.command)
  end)
end)
