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
  local notes, queue_state, pending_runs, refreshes

  before_each(function()
    saved = {
      config = office._config,
      runner = sync._runner,
      refresh = sync._refresh,
      notify = sync._notify,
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
  end)

  after_each(function()
    office._config = saved.config
    sync._runner = saved.runner
    sync._refresh = saved.refresh
    sync._notify = saved.notify
    sync._running = false
  end)

  it("runs every source in parallel and reports the queue diff", function()
    assert.is_true(sync.run())
    assert.matches("syncing: one, two", notes[1].msg)
    assert.is_function(pending_runs.one)
    assert.is_function(pending_runs.two)
    queue_state = items("b", "c")
    pending_runs.one(0, "", "")
    assert.matches("syncing: two", notes[#notes].msg)
    assert.is_true(sync.running())
    pending_runs.two(0, "", "")
    assert.is_false(sync.running())
    assert.equals(2, refreshes)
    local last = notes[#notes].msg
    assert.matches("%+1 %-1", last)
    assert.matches("%+ task c", last)
    assert.matches("%- task a", last)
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
