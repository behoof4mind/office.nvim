-- Dependency surfacing: a task is blocked while any task it depends on is still in the queue;
-- the reverse (blocks) is computed too, and blocked tasks are forced to the blocked stage.
local queue = require("office.queue")

describe("queue dependency resolution", function()
  it("marks a task blocked while its dependency is still pending", function()
    local items = queue._resolve_dependencies({
      { id = "slack", description = "Answer Slack", depends = {}, stage = "idle" },
      { id = "pr", description = "Review PR", depends = { "slack" }, stage = "reviewing" },
    })
    local pr = items[2]
    assert.is_true(pr.blocked)
    assert.equals("blocked", pr.stage)
    assert.same({ "slack" }, pr.blocked_by)
  end)

  it("computes the reverse 'blocks' edge", function()
    local items = queue._resolve_dependencies({
      { id = "slack", description = "Answer Slack", depends = {} },
      { id = "pr", description = "Review PR", depends = { "slack" } },
    })
    assert.same({ "pr" }, items[1].blocks)
  end)

  it("is not blocked when the dependency is absent (done / not pending)", function()
    local items = queue._resolve_dependencies({
      {
        id = "pr",
        description = "Review PR",
        depends = { "already-done-uuid" },
        stage = "reviewing",
      },
    })
    assert.is_false(items[1].blocked)
    assert.equals("reviewing", items[1].stage)
  end)
end)
