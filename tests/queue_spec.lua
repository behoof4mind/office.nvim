-- T012: Taskwarrior export JSON -> QueueItem mapping + stage/in_flight derivation
-- (data-model.md QueueItem.stage, QueueItem.in_flight).
local tw = require("office.queue.adapters.taskwarrior")

local function task(overrides)
  return vim.tbl_extend("force", {
    uuid = "abc-123",
    description = "Fix auth timeout",
    project = "auth",
    priority = "H",
    tags = {},
    annotations = {},
  }, overrides or {})
end

describe("taskwarrior.map_item", function()
  it("maps core fields", function()
    local item = tw.map_item(task())
    assert.equals("abc-123", item.id)
    assert.equals("Fix auth timeout", item.description)
    assert.equals("auth", item.project)
    assert.equals("H", item.priority)
  end)

  it("derives idle when untouched", function()
    local item = tw.map_item(task())
    assert.equals("idle", item.stage)
    assert.is_false(item.in_flight)
  end)

  it("derives active when started with no stage tag", function()
    local item = tw.map_item(task({ start = "20260101T000000Z" }))
    assert.equals("active", item.stage)
    assert.is_true(item.in_flight)
  end)

  it("derives stage from tags (first match wins)", function()
    assert.equals("reviewing", tw.map_item(task({ tags = { "reviewing" } })).stage)
    assert.equals("blocked", tw.map_item(task({ tags = { "reviewing", "blocked" } })).stage)
    assert.equals("pr-open", tw.map_item(task({ tags = { "pr-open" } })).stage)
    assert.is_true(tw.map_item(task({ tags = { "implementing" } })).in_flight)
  end)

  it("maps annotations to {when,text}", function()
    local item =
      tw.map_item(task({ annotations = { { entry = "t1", description = "started review" } } }))
    assert.equals(1, #item.annotations)
    assert.equals("started review", item.annotations[1].text)
  end)

  it("extracts a PR url and a ticket key from annotations", function()
    local item = tw.map_item(task({
      annotations = {
        { entry = "t", description = "see https://github.com/org/repo/pull/42" },
        { entry = "t", description = "tracks PT-88" },
      },
    }))
    assert.matches("pull/42", item.pr_ref)
    assert.equals("PT-88", item.ticket_ref)
  end)
end)
