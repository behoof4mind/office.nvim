-- T061: watcher config validation (data-model.md Watcher.*), allowlist passthrough to the
-- launched agent (FR-023), and draft-only policy in the brief (FR-024).
local watchers = require("office.watchers")
local config = require("office.config")

local REGISTRIES = { hosts = { tmux = true }, queues = { taskwarrior = true } }

local function valid_profile()
  return {
    queue = { adapter = "taskwarrior" },
    agents = { review = { command = { "claude" }, host = "tmux", identity = "x" } },
    actions = { o = { agent = "review", stage_tag = "reviewing" } },
    watchers = {
      slack = {
        host = "tmux",
        identity = "work",
        cadence = "10m",
        sources = { { kind = "slack", channel = "#general" } },
        triggers = { { match = { kind = "mention" }, on_match = { create_task = true } } },
        allowed_tools = { "mcp__Slack__read", "mcp__Slack__search" },
      },
    },
  }
end

local function watcher()
  return valid_profile().watchers.slack
end

describe("watchers.build_command", function()
  it("scopes the launched agent with --allowedTools (FR-023)", function()
    local argv = watchers.build_command(watcher(), "slack")
    local joined = table.concat(argv, " ")
    assert.matches("%-%-allowedTools", joined)
    assert.matches("mcp__Slack__read,mcp__Slack__search", joined)
  end)

  it("self-loops on the cadence", function()
    local joined = table.concat(watchers.build_command(watcher(), "slack"), " ")
    assert.matches("while true", joined)
    assert.matches("sleep 600", joined) -- 10m
  end)
end)

describe("watchers.build_brief", function()
  it("encodes sources, cadence, and a draft-only policy (FR-024)", function()
    local brief = watchers.build_brief(watcher())
    assert.matches("DRAFT%-ONLY", brief)
    assert.matches("general", brief)
    assert.matches("10m", brief)
  end)
end)

describe("config.validate watchers", function()
  it("accepts a fully-specified watcher", function()
    assert.has_no.errors(function()
      config.validate(valid_profile(), REGISTRIES)
    end)
  end)

  it("rejects a watcher missing allowed_tools (Principle V)", function()
    local p = valid_profile()
    p.watchers.slack.allowed_tools = nil
    local ok, err = pcall(config.validate, p, REGISTRIES)
    assert.is_false(ok)
    assert.matches("watchers.slack.allowed_tools", err)
  end)
end)
