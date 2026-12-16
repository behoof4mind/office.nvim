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

  it("maps bugwarrior jira and gitlab udas", function()
    local item = tw.map_item(task({
      jiraid = "PRJ-3630",
      jiraurl = "https://tracker.example.com/browse/PRJ-3630",
      jiraparent = "PRJ-3391",
      jiraparentsummary = "Epic title",
      gitlaburl = "https://git.example.com/group/repo/-/merge_requests/497",
    }))
    assert.equals("PRJ-3630", item.ticket_ref)
    assert.equals("https://tracker.example.com/browse/PRJ-3630", item.ticket_url)
    assert.equals("PRJ-3391", item.epic_ref)
    assert.equals("Epic title", item.epic_title)
    assert.matches("merge_requests/497", item.pr_ref)
  end)

  it("falls back to an epic_ tag for the epic", function()
    assert.equals("PRJ-3391", tw.map_item(task({ tags = { "epic_PRJ_3391" } })).epic_ref)
  end)

  it("groups items by epic, no-epic last, queue order kept", function()
    local list = require("office.ui.list")
    local groups = list.group_by_epic({
      { id = "1" },
      { id = "2", epic_ref = "E-2", epic_title = "Two" },
      { id = "3", epic_ref = "E-1" },
      { id = "4", epic_ref = "E-2" },
    })
    assert.equals(3, #groups)
    assert.equals("E-2", groups[1].epic_ref)
    assert.equals("Two", groups[1].epic_title)
    assert.same({ "2", "4" }, { groups[1].items[1].id, groups[1].items[2].id })
    assert.equals("E-1", groups[2].epic_ref)
    assert.is_nil(groups[3].epic_ref)
    assert.equals("1", groups[3].items[1].id)
  end)

  it("builds a ticket url from the key and tracker site", function()
    local tracker = require("office.integrations.tracker")
    assert.equals("https://u", tracker.url({ ticket_ref = "K-1", ticket_url = "https://u" }))
    assert.is_nil(tracker.url({}))
  end)
end)
