-- T058: finder content index (data-model.md FinderEntry.haystack, FinderEntry.artifact_hit;
-- FR-001e/f). A term only in an annotation or an artifact body still matches; a body hit sets
-- artifact_hit; resolve returns the right task_id.
local finder = require("office.ui.finder")

local items = {
  {
    id = "t1",
    description = "Fix auth timeout",
    project = "auth",
    tags = { "reviewing" },
    annotations = { { when = "x", text = "customer escalation banana" } },
  },
  { id = "t2", description = "Bump deps", project = "infra", tags = {}, annotations = {} },
}

local files = {
  { path = "/briefs/t1.md", kind = "brief", text = "detailed brief mentions pineapple and t1" },
}

describe("finder.build_entries", function()
  it("includes annotations in the base haystack", function()
    local entries = finder.build_entries(items, { include_bodies = false })
    local e1 = entries[1]
    assert.matches("banana", e1.base)
  end)

  it("attaches artifact bodies when include_bodies", function()
    local entries = finder.build_entries(items, { include_bodies = true, files = files })
    assert.equals(1, #entries[1].artifacts)
    assert.equals(0, #entries[2].artifacts)
  end)
end)

describe("finder.match", function()
  it("matches a term present only in an annotation (no artifact_hit)", function()
    local entries = finder.build_entries(items, { include_bodies = false })
    local matched, hit = finder.match(entries[1], "banana")
    assert.is_true(matched)
    assert.is_nil(hit)
  end)

  it("matches a term present only in an artifact body and sets artifact_hit", function()
    local entries = finder.build_entries(items, { include_bodies = true, files = files })
    local matched, hit = finder.match(entries[1], "pineapple")
    assert.is_true(matched)
    assert.is_not_nil(hit)
    assert.matches("t1%.md", hit.path)
    assert.equals("brief", hit.kind)
  end)

  it("does not match an unrelated term", function()
    local entries = finder.build_entries(items, { include_bodies = true, files = files })
    assert.is_false((finder.match(entries[2], "pineapple")))
  end)
end)

describe("finder.resolve", function()
  it("returns the task_id and the artifact_hit for a body match", function()
    local entries = finder.build_entries(items, { include_bodies = true, files = files })
    local res = finder.resolve(entries[1], "pineapple")
    assert.equals("t1", res.task_id)
    assert.is_not_nil(res.artifact_hit)
  end)
end)
