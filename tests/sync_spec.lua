local sync = require("office.sync")
local config = require("office.config")

local REGISTRIES = { hosts = { tmux = true }, queues = { taskwarrior = true } }

local function profile(extra)
  return vim.tbl_extend("force", {
    queue = { adapter = "taskwarrior" },
    agents = { review = { command = { "claude" }, host = "tmux", identity = "x" } },
    actions = { o = { agent = "review", stage_tag = "reviewing" } },
  }, extra or {})
end

local function items(...)
  local out = {}
  for _, id in ipairs({ ... }) do
    out[#out + 1] = { id = id, description = "task " .. id }
  end
  return out
end

describe("sync.diff", function()
  it("counts added and removed items by id", function()
    local added, removed = sync.diff(items("a", "b", "c"), items("b", "c", "d", "e"))
    assert.same(
      { "d", "e" },
      vim.tbl_map(function(i)
        return i.id
      end, added)
    )
    assert.same(
      { "a" },
      vim.tbl_map(function(i)
        return i.id
      end, removed)
    )
  end)

  it("reports nothing when the queue is unchanged", function()
    local added, removed = sync.diff(items("a"), items("a"))
    assert.equals(0, #added)
    assert.equals(0, #removed)
  end)
end)

describe("sync.summary", function()
  it("lists descriptions and names failed sources with their stderr tail", function()
    local msg, level = sync.summary(
      items("n"),
      {},
      { { name = "<SOURCE>", code = 3, detail = "boom" } }
    )
    assert.matches("%+1 %-0", msg)
    assert.matches("%+ task n", msg)
    assert.matches("failed <SOURCE> %(exit 3%): boom", msg)
    assert.equals(vim.log.levels.WARN, level)
  end)

  it("caps long lists", function()
    local many = {}
    for i = 1, 12 do
      many[i] = { id = tostring(i), description = "d" .. i }
    end
    local msg, level = sync.summary(many, {}, {})
    assert.matches("and 4 more", msg)
    assert.equals(vim.log.levels.INFO, level)
  end)

  it("keeps the last stderr lines", function()
    assert.equals("b | c", sync.tail("a\nb\n\nc\n", 2))
  end)
end)

describe("sync.run", function()
  local office = require("office")
  local saved = {}
  local notes, queue_state, pending_runs, refreshes, tick, timer_stopped, clock, status_calls

  before_each(function()
    saved = {
      config = office._config,
      runner = sync._runner,
      refresh = sync._refresh,
      notify = sync._notify,
      timer = sync._timer,
      now = sync._now,
      replaces = sync._replaces,
      on_status = sync._on_status,
    }
    office._config = profile({
      sync = {
        { name = "one", command = { "true" } },
        { name = "two", command = { "true" } },
      },
    })
    notes, pending_runs, refreshes = {}, {}, 0
    queue_state = items("a", "b")
    sync._running = false
    sync._notify = function(msg, level)
      notes[#notes + 1] = { msg = msg, level = level }
    end
    sync._refresh = function(cb)
      refreshes = refreshes + 1
      if cb then
        cb(vim.deepcopy(queue_state), nil)
      end
    end
    sync._runner = function(spec, cb)
      pending_runs[spec.name] = cb
    end
    tick, timer_stopped, clock, status_calls = nil, false, 1000, 0
    sync._timer = function(_, fn)
      tick = fn
      return function()
        timer_stopped = true
      end
    end
    sync._now = function()
      return clock
    end
    sync._replaces = function()
      return true
    end
    sync._on_status = function()
      status_calls = status_calls + 1
    end
  end)

  after_each(function()
    office._config = saved.config
    sync._runner = saved.runner
    sync._refresh = saved.refresh
    sync._notify = saved.notify
    sync._timer = saved.timer
    sync._now = saved.now
    sync._replaces = saved.replaces
    sync._on_status = saved.on_status
    sync._running = false
    sync._status = nil
  end)

  it("runs every source in parallel and reports the queue diff", function()
    assert.is_true(sync.run())
    assert.matches("syncing one, two 0s", notes[1].msg)
    assert.is_function(pending_runs.one)
    assert.is_function(pending_runs.two)
    queue_state = items("b", "c")
    pending_runs.one(0, "", "")
    assert.matches("syncing two", notes[#notes].msg)
    assert.is_true(sync.running())
    pending_runs.two(0, "", "")
    assert.is_false(sync.running())
    assert.equals(2, refreshes)
    local last = notes[#notes].msg
    assert.matches("%+1 %-1", last)
    assert.matches("%+ task c", last)
    assert.matches("%- task a", last)
  end)

  it("ticks the progress with elapsed time until the run ends", function()
    sync.run()
    clock = clock + 23
    tick()
    assert.matches("syncing one, two 23s", notes[#notes].msg)
    assert.are_not.equal(notes[1].msg:sub(1, 3), notes[#notes].msg:sub(1, 3))
    assert.matches("syncing one, two 23s", (sync.status_line()))
    pending_runs.one(0, "", "")
    pending_runs.two(0, "", "")
    assert.is_true(timer_stopped)
    local count = #notes
    tick()
    assert.equals(count, #notes)
  end)

  it("keeps plain vim.notify quiet between state changes but still ticks the status", function()
    sync._replaces = function()
      return false
    end
    sync.run()
    local count, calls = #notes, status_calls
    clock = clock + 5
    tick()
    assert.equals(count, #notes)
    assert.equals(calls + 1, status_calls)
    assert.matches("5s", (sync.status_line()))
  end)

  it("leaves the result in the status line", function()
    sync.run()
    queue_state = items("b", "c")
    pending_runs.one(0, "", "")
    pending_runs.two(0, "", "")
    local text, hl = sync.status_line()
    assert.matches("^last sync %d%d:%d%d: %+1 %-1$", text)
    assert.equals("OfficeCount", hl)
    sync.run()
    pending_runs.one(2, "nope", "")
    pending_runs.two(0, "", "")
    text, hl = sync.status_line()
    assert.matches("failed one$", text)
    assert.equals("OfficeBlocked", hl)
  end)

  it("refuses a second run while one is in flight", function()
    sync.run()
    local runner_calls = vim.tbl_count(pending_runs)
    assert.is_false(sync.run())
    assert.equals(runner_calls, vim.tbl_count(pending_runs))
    assert.matches("already running", notes[#notes].msg)
    pending_runs.one(0, "", "")
    pending_runs.two(0, "", "")
    assert.is_false(sync.running())
    assert.is_true(sync.run())
  end)

  it("names a failed source and still refreshes", function()
    sync.run()
    pending_runs.one(1, "line1\nauth failed\n", "")
    pending_runs.two(0, "", "")
    local last = notes[#notes]
    assert.matches("failed one %(exit 1%): line1 | auth failed", last.msg)
    assert.equals(vim.log.levels.WARN, last.level)
    assert.equals(2, refreshes)
  end)

  it("treats a runner that throws as a failed source", function()
    sync._runner = function(spec, cb)
      if spec.name == "one" then
        error("spawn failed")
      end
      cb(0, "", "")
    end
    sync.run()
    assert.is_false(sync.running())
    assert.matches("failed one %(exit %-1%)", notes[#notes].msg)
  end)

  it("only refreshes when the profile has no sync sources", function()
    office._config = profile()
    assert.is_false(sync.run())
    assert.equals(1, refreshes)
    assert.is_false(sync.running())
  end)
end)

describe("config.validate sync", function()
  it("accepts a list of named argv commands", function()
    assert.has_no.errors(function()
      config.validate(
        profile({ sync = { { name = "<SOURCE>", command = { "<CMD>" }, timeout = 60 } } }),
        REGISTRIES
      )
    end)
  end)

  it("rejects an empty command", function()
    local ok, e =
      pcall(config.validate, profile({ sync = { { name = "x", command = {} } } }), REGISTRIES)
    assert.is_false(ok)
    assert.matches("sync%[1%]%.command", e)
  end)

  it("rejects duplicate names", function()
    local ok, e = pcall(
      config.validate,
      profile({ sync = { { name = "x", command = { "a" } }, { name = "x", command = { "b" } } } }),
      REGISTRIES
    )
    assert.is_false(ok)
    assert.matches("duplicates", e)
  end)
end)

describe("default notify", function()
  local real = vim.notify
  local got

  before_each(function()
    got = {}
    vim.notify = function(msg, level, opts)
      got[#got + 1] = { msg = msg, opts = opts }
    end
    sync._notif = nil
  end)

  after_each(function()
    vim.notify = real
  end)

  it("keeps progress on screen until replaced and shows the result for 15s", function()
    sync._notify("working", vim.log.levels.INFO, true)
    sync._notify("done", vim.log.levels.INFO)
    assert.is_false(got[1].opts.timeout)
    assert.equals(15000, got[2].opts.timeout)
    assert.equals(got[1].opts.id, got[2].opts.id)
  end)

  it("drops a stale replace handle instead of losing the message", function()
    vim.notify = function(msg, level, opts)
      if opts.replace then
        error("notification closed")
      end
      got[#got + 1] = { msg = msg, opts = opts }
      return { id = #got }
    end
    sync._notif = { id = 99 }
    sync._notify("done", vim.log.levels.INFO)
    assert.equals("done", got[1].msg)
    assert.same({ id = 1 }, sync._notif)
  end)
end)

describe("default runner", function()
  it("runs a real command without blocking and returns its exit code and stderr", function()
    local got
    sync._runner(
      { name = "sh", command = { "sh", "-c", "echo oops >&2; exit 4" } },
      function(code, stderr)
        got = { code = code, stderr = stderr }
      end
    )
    assert.is_nil(got)
    vim.wait(5000, function()
      return got ~= nil
    end)
    assert.equals(4, got.code)
    assert.matches("oops", got.stderr)
  end)
end)
