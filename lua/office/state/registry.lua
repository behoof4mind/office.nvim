-- Session registry (data-model.md AgentSession/SessionRegistry). Backs onto the persisted
-- store (FR-010), drives reattach + staleness reconciliation on restart (FR-011), and enforces
-- one live TASK session per task_id (FR-008a). Watcher sessions are keyed by watcher name.
local store = require("office.state.store")

local M = {}

local function reg()
  local r = store.doc().registry
  r.by_task = r.by_task or {}
  r.by_watcher = r.by_watcher or {}
  r.by_name = r.by_name or {} -- sessions discovered on the host (chief/terminal-spawned)
  r.history = r.history or {}
  return r
end

--- Add a session (kind decides the key). FR-008a: a living task session replaces no other.
function M.add(sess)
  local r = reg()
  if sess.kind == "watcher" then
    r.by_watcher[sess.watcher] = sess
  else
    r.by_task[sess.task_id] = sess
  end
  store.snapshot()
end

--- The live task session for a task id (or nil).
function M.for_task(task_id)
  return reg().by_task[task_id]
end

function M.for_watcher(name)
  return reg().by_watcher[name]
end

--- Any live session for a task (plugin-owned or discovered team member).
function M.any_session_for_task(task_id)
  local r = reg()
  if r.by_task[task_id] then
    return r.by_task[task_id]
  end
  for _, s in pairs(r.by_name) do
    if s.task_id == task_id then
      return s
    end
  end
  return nil
end

-- Move a session into history (kept, never dropped — FR-011).
local function archive(sess, status)
  sess.status = status
  table.insert(reg().history, 1, sess)
end

--- Terminate a session by key (task id or watcher name). Host kill is the caller's job.
function M.terminate(key)
  local r = reg()
  local sess = r.by_task[key]
  if sess then
    r.by_task[key] = nil
    archive(sess, "terminated")
  else
    sess = r.by_watcher[key]
    if sess then
      r.by_watcher[key] = nil
      archive(sess, "terminated")
    end
  end
  store.snapshot()
  return sess
end

--- Remove a session object from whatever map holds it and archive it with `status`.
function M.drop(sess, status)
  local r = reg()
  for _, map in ipairs({ r.by_task, r.by_watcher, r.by_name }) do
    for key, s in pairs(map) do
      if s == sess then
        map[key] = nil
      end
    end
  end
  archive(sess, status or "stale")
  store.snapshot()
end

--- Mark a session stale (its host pane/session is gone). Kept in history (FR-011).
function M.mark_stale(sess)
  M.drop(sess, "stale")
end

--- A task session completed cleanly; record its outcome and archive it.
function M.complete(task_id, outcome)
  local r = reg()
  local sess = r.by_task[task_id]
  if sess then
    sess.outcome = outcome
    r.by_task[task_id] = nil
    archive(sess, "completed")
    store.snapshot()
  end
  return sess
end

--- Reattach on restart: living sessions stay; host-gone sessions become stale (kept).
--- cb() when all liveness checks finish.
function M.reattach(hosts, cb)
  local r = reg()
  local pending = 0
  local done = false
  local function finish()
    if done and pending == 0 and cb then
      cb()
    end
  end

  local function check(map)
    for key, sess in pairs(map) do
      local adapter = hosts.get(sess.host)
      if not adapter then
        map[key] = nil
        archive(sess, "stale")
      else
        pending = pending + 1
        adapter.is_alive(sess.locator, function(alive)
          if alive then
            sess.status = "living"
          else
            map[key] = nil
            archive(sess, "stale")
          end
          pending = pending - 1
          finish()
        end)
      end
    end
  end

  check(r.by_task)
  check(r.by_watcher)
  check(r.by_name)
  done = true
  store.snapshot()
  finish()
end

-- Parse an office session name `office_<taskid>_<role>` -> task_id, role.
local function parse_name(name)
  return name:match("^office_(.+)_([^_]+)$")
end

--- Discover `office_*` sessions on the hosts and add any the plugin isn't already tracking
--- (e.g. workers the chief or the terminal office spawned). Keyed by session name, so a task
--- may have several (a review team). cb() when done.
function M.discover(hosts, cb)
  local r = reg()
  -- Names the plugin already tracks, to avoid double-listing.
  local known = {}
  for _, map in ipairs({ r.by_task, r.by_watcher }) do
    for _, s in pairs(map) do
      if s.locator and s.locator.session then
        known[s.locator.session] = true
      end
    end
  end

  local names = hosts.names and hosts.names() or {}
  local pending, done = 0, false
  local function finish()
    if done and pending == 0 then
      store.snapshot()
      if cb then
        cb()
      end
    end
  end

  for host_name in pairs(names) do
    local adapter = hosts.get(host_name)
    if adapter and adapter.discover then
      pending = pending + 1
      adapter.discover(function(found)
        for _, s in ipairs(found or {}) do
          if not known[s.name] and not r.by_name[s.name] then
            local task_id, role = parse_name(s.name)
            r.by_name[s.name] = {
              kind = "task",
              task_id = task_id,
              agent = role,
              host = host_name,
              locator = s.locator,
              status = "living",
              started_at = 0,
              discovered = true,
            }
          end
        end
        pending = pending - 1
        finish()
      end)
    end
  end
  done = true
  finish()
end

--- Reconcile the view against the queue: drop live task sessions whose task vanished.
function M.reconcile(queue_items)
  local present = {}
  for _, it in ipairs(queue_items or {}) do
    present[it.id] = true
  end
  local r = reg()
  for id, sess in pairs(r.by_task) do
    if not present[id] then
      r.by_task[id] = nil
      archive(sess, "stale")
    end
  end
  store.snapshot()
end

--- Best-effort recovery used at setup (FR-011): reattach known sessions + discover new ones.
function M.recover()
  local hosts = require("office.dispatch.hosts")
  M.reattach(hosts, function()
    M.discover(hosts, function()
      pcall(function()
        require("office.ui.office").render()
      end)
    end)
  end)
end

--- View for the sessions pane.
function M.snapshot_view()
  return reg()
end

return M
