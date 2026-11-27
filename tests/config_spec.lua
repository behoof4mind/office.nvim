-- T011: profile validation (data-model.md OfficeProfile/Agent/Action/Watcher/UiConfig).
-- Asserts required fields error by name and NO company default is substituted (FR-016/FR-017).
local config = require("office.config")

local REGISTRIES = {
  hosts = { tmux = true, wezterm = true },
  queues = { taskwarrior = true },
}

local function valid_profile()
  return {
    queue = { adapter = "taskwarrior" },
    agents = {
      review = { command = { "claude" }, host = "tmux", identity = "work" },
    },
    actions = {
      o = { agent = "review", stage_tag = "reviewing" },
    },
  }
end

describe("config.validate", function()
  it("accepts a minimal valid profile", function()
    assert.has_no.errors(function()
      config.validate(valid_profile(), REGISTRIES)
    end)
  end)

  it("errors naming a missing queue", function()
    local p = valid_profile()
    p.queue = nil
    local ok, err = pcall(config.validate, p, REGISTRIES)
    assert.is_false(ok)
    assert.matches("queue", err)
    assert.matches("no default", err)
  end)

  it("errors on an unregistered queue adapter (no fallback)", function()
    local p = valid_profile()
    p.queue.adapter = "nope"
    local ok, err = pcall(config.validate, p, REGISTRIES)
    assert.is_false(ok)
    assert.matches("queue.adapter", err)
  end)

  it("errors when an agent lacks a required field", function()
    local p = valid_profile()
    p.agents.review.identity = nil
    local ok, err = pcall(config.validate, p, REGISTRIES)
    assert.is_false(ok)
    assert.matches("agents.review.identity", err)
  end)

  it("errors when an action references an unknown agent", function()
    local p = valid_profile()
    p.actions.o.agent = "ghost"
    local ok, err = pcall(config.validate, p, REGISTRIES)
    assert.is_false(ok)
    assert.matches("actions.o.agent", err)
  end)

  it("errors on an unknown ui pane", function()
    local p = valid_profile()
    p.ui = { panes = { "list", "bogus" } }
    local ok, err = pcall(config.validate, p, REGISTRIES)
    assert.is_false(ok)
    assert.matches("ui.panes", err)
  end)

  it("validates watcher required fields", function()
    local p = valid_profile()
    p.watchers = { w = { command = { "claude" }, host = "tmux", identity = "work" } }
    local ok, err = pcall(config.validate, p, REGISTRIES)
    assert.is_false(ok)
    assert.matches("watchers.w.cadence", err)
  end)
end)
