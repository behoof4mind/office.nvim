-- Watchers (US7): background agents run as long-lived DETACHED SELF-LOOPING sessions. The
-- plugin is a thin wrapper — it spawns/monitors/starts/stops a watcher and passes it its
-- sources, triggers, and an allowed_tools allowlist (FR-022/FR-023). It never polls Slack or
-- holds a secret, and a trigger only ever writes queue drafts — never an outward send (FR-024).
local log = require("office.log")

local M = {}

local function watcher_cfg(name)
  local cfg = require("office").config()
  local w = (cfg.watchers or {})[name]
  if not w then
    error("office: no such watcher '" .. tostring(name) .. "'", 0)
  end
  return w
end

--- Build the brief appended to the launched agent (sources/triggers/cadence + draft-only rule).
--- Pure + testable.
function M.build_brief(watcher)
  return vim.json.encode({
    role = "watcher",
    cadence = watcher.cadence,
    sources = watcher.sources,
    triggers = watcher.triggers,
    -- A watcher may override the default (Slack-oriented) policy, e.g. a Jira watcher whose
    -- sources are JQL queries rather than channels. Unset → the default below.
    policy = watcher.policy or table.concat({
      "You are a background watcher. Check the `sources` above and, for messages matching a",
      "`trigger`, create a Taskwarrior task via Bash: ",
      "`task add '<short summary>' project:<channel> +from-slack`.",
      "DEDUPE: before adding, run `task export +from-slack` and skip anything you already",
      "captured (match on the message link/text). Keep summaries one line.",
      "DRAFT-ONLY: only create/update queue tasks — NEVER reply, post, DM, or merge anywhere.",
    }, " "),
  })
end

-- Parse a cadence like "10m"/"30s"/"1h" into seconds.
local function cadence_seconds(c)
  local n, unit = tostring(c or "10m"):match("^(%d+)%s*([smh]?)$")
  n = tonumber(n) or 10
  unit = (unit == nil or unit == "") and "m" or unit
  return unit == "s" and n or (unit == "h" and n * 3600 or n * 60)
end

-- Path to the per-watcher "resume" marker. Present = the next cycle should do a full
-- catch-up read (the watcher's own policy consumes and deletes it). Written on start for
-- watchers with catchup_on_resume = true (e.g. the Slack watcher, which is edge-triggered on
-- a cursor and would otherwise lose everything older than its capped window during downtime).
local function resume_marker_path(name)
  local dir = vim.fs.joinpath(vim.fn.stdpath("state"), "office.nvim")
  vim.fn.mkdir(dir, "p")
  return vim.fs.joinpath(dir, "watcher_" .. (name or "watcher") .. "_resume")
end

-- Write the brief to a file so the long text stays out of the command line.
local function write_brief(watcher, name)
  local dir = vim.fs.joinpath(vim.fn.stdpath("state"), "office.nvim")
  vim.fn.mkdir(dir, "p")
  local path = vim.fs.joinpath(dir, "watcher_" .. (name or "watcher") .. "_brief.md")
  local fd = io.open(path, "w")
  if fd then
    fd:write(M.build_brief(watcher))
    fd:close()
  end
  return path
end

--- Build the launch argv. If the profile sets `command`, it's used verbatim (advanced).
--- Otherwise build a self-looping `claude -p` scoped by --allowedTools, with the brief from a
--- file, sleeping `cadence` between runs (FR-021/FR-023). Pure-ish (writes the brief file).
function M.build_command(watcher, name)
  if watcher.command then
    return watcher.command
  end
  local tools = table.concat(watcher.allowed_tools or {}, ",")
  local brief = write_brief(watcher, name)
  local secs = cadence_seconds(watcher.cadence)
  -- Optional cheaper model for the watcher loop (e.g. "haiku") — triage is simple, so a small
  -- model cuts the recurring per-cycle cost. Omitted entirely when unset (default model).
  local model = watcher.model and (" --model " .. watcher.model) or ""
  local prompt = "Check the configured sources and apply the triggers from your brief: "
    .. "create or update Taskwarrior tasks. Draft-only — never reply, post, or merge."
  local inner = ("while true; claude -p%s --allowedTools %s --append-system-prompt-file %s %s; sleep %d; end"):format(
    model,
    tools,
    vim.fn.shellescape(brief),
    vim.fn.shellescape(prompt),
    secs
  )
  return { "fish", "-l", "-i", "-c", inner }
end

--- Apply a trigger's on_match as a QUEUE write only (FR-024). Never an outward send.
function M.apply_on_match(task_id, on_match)
  local queue = require("office.queue")
  if on_match.annotate and task_id then
    queue.write_outcome(task_id, on_match.annotate, function() end)
  end
  if on_match.stage_tag and task_id then
    queue.mark_in_flight(
      task_id,
      on_match.stage_tag,
      "watcher: " .. on_match.stage_tag,
      function() end
    )
  end
  if on_match.create_task then
    -- Draft creation is performed by the agent via its allowed tools (wrapper model); the
    -- plugin only records the intent. No outward call here.
    log.info("watcher requested a new draft task")
  end
end

--- Start every watcher flagged `autostart = true` in the profile (called from setup).
function M.autostart()
  local cfg = require("office").config()
  for name, w in pairs(cfg.watchers or {}) do
    if w.autostart and not require("office.state.registry").for_watcher(name) then
      M.start(name)
    end
  end
end

--- Start a watcher as a detached self-looping session.
function M.start(name)
  local w = watcher_cfg(name)
  local registry = require("office.state.registry")

  -- One living session per watcher: stop an existing one first (no hard lock).
  if registry.for_watcher(name) then
    M.stop(name)
  end

  -- Catch-up-on-resume: drop a marker BEFORE launch so the FIRST cycle after a (re)start reads
  -- from the stored cursor across the whole downtime, not just the capped window. The watcher's
  -- policy deletes the marker after that first read, so later cycles stay capped.
  if w.catchup_on_resume then
    local fd = io.open(resume_marker_path(name), "w")
    if fd then
      fd:write("1")
      fd:close()
    end
  end

  local request = {
    kind = "watcher",
    watcher = name,
    agent = name,
    command = M.build_command(w, name),
    host = w.host,
    identity = w.identity,
    allowed_tools = w.allowed_tools,
  }
  require("office.dispatch").launch(request, {}, function(ok, err)
    if ok then
      log.info("watcher '" .. name .. "' started")
      pcall(function()
        require("office.ui.office").render()
      end)
    else
      log.error("watcher '" .. name .. "' failed to start: " .. tostring(err))
    end
  end)
end

--- Stop a watcher (terminate its session).
function M.stop(name)
  local registry = require("office.state.registry")
  local sess = registry.for_watcher(name)
  if not sess then
    return log.warn("watcher '" .. name .. "' is not running")
  end
  local host = require("office.dispatch.hosts").get(sess.host)
  local function finish()
    registry.terminate(name)
    pcall(function()
      require("office.ui.office").render()
    end)
  end
  if host then
    host.kill(sess.locator, finish)
  else
    finish()
  end
end

function M.restart(name)
  M.stop(name)
  vim.defer_fn(function()
    M.start(name)
  end, 200)
end

--- Toggle one watcher: stop it if running, else start it.
function M.toggle(name)
  if require("office.state.registry").for_watcher(name) then
    M.stop(name)
  else
    M.start(name)
  end
end

-- All watcher names defined in the active profile.
local function all_watcher_names()
  local cfg = require("office").config()
  local names = {}
  for name in pairs(cfg.watchers or {}) do
    names[#names + 1] = name
  end
  return names
end

--- Start every watcher in the profile.
function M.start_all()
  for _, name in ipairs(all_watcher_names()) do
    M.start(name)
  end
end

--- Stop every running watcher.
function M.stop_all()
  local registry = require("office.state.registry")
  for _, name in ipairs(all_watcher_names()) do
    if registry.for_watcher(name) then
      M.stop(name)
    end
  end
end

--- Restart every watcher.
function M.restart_all()
  for _, name in ipairs(all_watcher_names()) do
    M.restart(name)
  end
end

--- Toggle the whole fleet: if ANY watcher is running, stop all; otherwise start all.
function M.toggle_all()
  local registry = require("office.state.registry")
  local any_running = false
  for _, name in ipairs(all_watcher_names()) do
    if registry.for_watcher(name) then
      any_running = true
      break
    end
  end
  if any_running then
    M.stop_all()
  else
    M.start_all()
  end
end

--- Attach/inspect a watcher (viewing only). Respects the host's attach_mode.
function M.inspect(name)
  local sess = require("office.state.registry").for_watcher(name)
  if not sess then
    return log.warn("watcher '" .. name .. "' is not running")
  end
  require("office.dispatch").open_session(sess)
end

--- Print watcher statuses (:Office watchers).
function M.list_status()
  local cfg = require("office").config()
  local registry = require("office.state.registry")
  local lines = {}
  for name in pairs(cfg.watchers or {}) do
    local sess = registry.for_watcher(name)
    lines[#lines + 1] = ("%-20s %s"):format(
      name,
      sess and ("running (" .. sess.status .. ")") or "stopped"
    )
  end
  if #lines == 0 then
    lines[1] = "no watchers defined in the profile"
  end
  vim.notify("[office] watchers:\n" .. table.concat(lines, "\n"))
end

return M
