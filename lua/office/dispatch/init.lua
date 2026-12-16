-- Dispatch seam (contracts/dispatch-seam.md). Identity + action -> detached session via a
-- host adapter. Enforces one live task session per task (FR-008a), terminate+replace without a
-- hard lock (FR-008b), and the in-flight guard: a failed spawn never marks the item (FR-008).
-- Draft-only: this only spawns sessions and writes back to the queue — never an outward send.
local log = require("office.log")

local M = {}

local POLL_MS = 4000

local function sanitize(s)
  return (tostring(s):gsub("[^%w_%-]", "_"))
end

local function session_name(request)
  return ("office_%s_%s"):format(
    sanitize(request.task_id or request.watcher),
    sanitize(request.action or request.agent)
  )
end

-- Fish single-quote: safe to embed arbitrary text inside a `fish -c '...'` string.
local function fish_quote(s)
  return "'" .. tostring(s):gsub("\\", "\\\\"):gsub("'", "\\'") .. "'"
end

-- Compose the opening prompt handed to the agent so it works ON the task (not a blank session).
-- Uses action.prompt (a template with {field} placeholders) or a sensible default.
local function compose_prompt(action, task)
  task = task or {}
  if action.prompt then
    return (action.prompt:gsub("{([%w_]+)}", function(k)
      return tostring(task[k] or "")
    end))
  end
  local parts = { "Work on this office task: " .. (task.description or "(no description)") }
  if task.pr_ref then
    parts[#parts + 1] = "PR: " .. task.pr_ref
  end
  if task.ticket_ref then
    parts[#parts + 1] = "Ticket: " .. task.ticket_ref
  end
  if task.epic_ref then
    parts[#parts + 1] = "Epic: "
      .. task.epic_ref
      .. (task.epic_title and (" " .. task.epic_title) or "")
  end
  if task.project then
    parts[#parts + 1] = "Project: " .. task.project
  end
  return table.concat(parts, ". ")
end

-- Substitute {prompt}/{description}/{pr_ref}/{ticket_ref}/{project}/{id} in each argv element.
-- A placeholder that IS a whole element -> raw (a real argv word). Embedded in a larger string
-- (i.e. inside a shell -c argument) -> fish-quoted so spaces/quotes are safe.
local function render_command(command, task, prompt)
  local vals = {
    prompt = prompt,
    description = task.description,
    pr_ref = task.pr_ref,
    ticket_ref = task.ticket_ref,
    project = task.project,
    id = task.id,
  }
  local out = {}
  for _, el in ipairs(command) do
    local whole = el:match("^{([%w_]+)}$")
    if whole and vals[whole] ~= nil then
      out[#out + 1] = tostring(vals[whole])
    else
      out[#out + 1] = (
        el:gsub("{([%w_]+)}", function(k)
          if vals[k] ~= nil then
            return fish_quote(vals[k])
          end
          return "{" .. k .. "}"
        end)
      )
    end
  end
  return out
end

local function short(s, n)
  s = s or ""
  if vim.fn.strdisplaywidth(s) > n then
    return vim.fn.strcharpart(s, 0, n - 1) .. "…"
  end
  return s
end

--- Resolve a profile action + task id into a dispatch request (exposed for tests).
function M._resolve(action_key, id)
  local cfg = require("office").config()
  local action = (cfg.actions or {})[action_key]
  if not action then
    error("office: no such action '" .. tostring(action_key) .. "'", 0)
  end
  local agent = (cfg.agents or {})[action.agent]
  local task = require("office.queue").get(id) or { id = id }
  local prompt = compose_prompt(action, task)
  return {
    kind = "task",
    task_id = id,
    action = action_key,
    agent = action.agent,
    command = render_command(agent.command, task, prompt),
    host = agent.host,
    identity = agent.identity,
    cwd = agent.cwd,
    stage_tag = action.stage_tag,
    title = action_key .. "·" .. action.agent .. ": " .. short(task.description or id, 30),
  }
end

-- Poll liveness; on completion, capture output, write it back, archive the session.
function M._poll(task_id, host_name, locator)
  local hosts = require("office.dispatch.hosts")
  local host = hosts.get(host_name)
  if not host or not (vim.uv or vim.loop) then
    return
  end
  local timer = (vim.uv or vim.loop).new_timer()
  timer:start(POLL_MS, POLL_MS, function()
    vim.schedule(function()
      host.is_alive(locator, function(alive)
        if alive then
          return
        end
        timer:stop()
        host.capture(locator, function(text)
          M._on_complete(task_id, text or "session ended")
        end)
      end)
    end)
  end)
end

--- Record a completed session's outcome back onto the queue item (FR-009).
function M._on_complete(task_id, outcome)
  local registry = require("office.state.registry")
  local queue = require("office.queue")
  local sess = registry.for_task(task_id)
  queue.write_outcome(task_id, outcome, function() end)
  if sess and sess.stage_tag then
    queue.clear_stage(task_id, sess.stage_tag, function() end)
  end
  registry.complete(task_id, outcome)
  pcall(function()
    require("office.ui.office").render()
  end)
end

--- Core launch. opts.replace=true terminates an existing live session first.
--- cb(ok, err). A failed spawn leaves the item NOT in-flight (FR-008 guard).
function M.launch(request, opts, cb)
  opts = opts or {}
  cb = cb or function() end
  local hosts = require("office.dispatch.hosts")
  local registry = require("office.state.registry")
  local queue = require("office.queue")

  local host = hosts.get(request.host)
  if not host then
    return cb(false, "unknown host: " .. tostring(request.host))
  end

  local function do_spawn()
    host.spawn({
      name = session_name(request),
      command = request.command,
      identity = request.identity,
      cwd = request.cwd,
      log = request.log,
      allowed_tools = request.allowed_tools,
      title = request.title,
    }, function(locator, err)
      if err or not locator then
        log.error(
          "dispatch: spawn failed for " .. tostring(request.task_id) .. ": " .. tostring(err)
        )
        return cb(false, err or "spawn failed") -- NO mark, NO registry entry (FR-008)
      end
      registry.add({
        kind = request.kind or "task",
        task_id = request.task_id,
        watcher = request.watcher,
        action = request.action,
        agent = request.agent,
        host = request.host,
        locator = locator,
        started_at = os.time(),
        status = "living",
        stage_tag = request.stage_tag,
      })
      if request.task_id and request.stage_tag then
        queue.mark_in_flight(
          request.task_id,
          request.stage_tag,
          "office: launched " .. (request.action or request.agent),
          function() end
        )
        M._poll(request.task_id, request.host, locator)
      end
      cb(true, nil)
    end)
  end

  local existing = request.task_id and registry.for_task(request.task_id)
  if existing and existing.status == "living" then
    if not opts.replace then
      return cb(false, "busy") -- caller prompts; never a hard lock (FR-008b)
    end
    host.kill(existing.locator, function()
      registry.terminate(request.task_id)
      do_spawn()
    end)
  else
    do_spawn()
  end
end

--- UI entry: run a profile action on a task, prompting to replace a live session (FR-008b).
function M.act(action_key, id)
  local queue = require("office.queue")
  id = id or queue.focused()
  if not id then
    return log.warn("no task focused")
  end
  local ok, request = pcall(M._resolve, action_key, id)
  if not ok then
    return log.error(tostring(request))
  end

  -- Guard: the task is blocked by unfinished dependencies (not a hard lock — you may override).
  local item = queue.get(id)
  if item and item.blocked then
    local n = #item.blocked_by
    local choice = vim.fn.confirm(
      ("This task is blocked by %d unfinished task(s). Launch anyway?"):format(n),
      "&Launch anyway\n&Cancel",
      2
    )
    if choice ~= 1 then
      return
    end
  end

  local existing = require("office.state.registry").for_task(id)
  local function after(launched, err)
    if launched then
      pcall(function()
        require("office.ui.office").render()
      end)
      if M.session_tabs() then
        M.popout(require("office.state.registry").for_task(id))
      end
    elseif err and err ~= "busy" then
      log.error("dispatch: " .. err)
    end
  end

  if existing and existing.status == "living" then
    vim.ui.select(
      { "Terminate & relaunch", "Cancel" },
      { prompt = "Task has a live session" },
      function(choice)
        if choice and choice:find("Terminate") then
          M.launch(request, { replace = true }, after)
        end
      end
    )
  else
    M.launch(request, {}, after)
  end
end

--- Open/attach a session for VIEWING ONLY (host still owns it, T034). Respects the host's
--- attach_mode: "terminal" hosts the attach command in an in-editor terminal (tmux); "oneshot"
--- fires the command and returns (wezterm just focuses its GUI pane).
function M.open_session(sess)
  if not sess then
    return log.warn("no session to open")
  end
  local host = require("office.dispatch.hosts").get(sess.host)
  if not host then
    return log.warn("unknown host: " .. tostring(sess.host))
  end

  -- Verify the session is still alive before attaching — the pane may have been closed.
  host.is_alive(sess.locator, function(alive)
    if not alive then
      require("office.state.registry").mark_stale(sess)
      log.warn("session is gone — marked stale")
      pcall(function()
        require("office.ui.office").render()
      end)
      return
    end
    if M.session_tabs() then
      return M.popout(sess)
    end
    local argv = host.attach_cmd(sess.locator)
    if host.attach_mode == "oneshot" then
      require("office.util.system").run(argv, {}, function(ok)
        if ok then
          log.info("focused session " .. (sess.task_id or sess.watcher or ""))
        end
      end)
      return
    end
    local ok, toggleterm = pcall(require, "toggleterm.terminal")
    if ok then
      toggleterm.Terminal:new({ cmd = table.concat(argv, " "), close_on_exit = false }):toggle()
    else
      vim.cmd("botright split | terminal " .. table.concat(argv, " "))
    end
  end)
end

-- argv prefix that opens a new terminal tab running the given command (default: wezterm).
local function terminal_spawn()
  local ui = require("office").config().ui or {}
  return ui.terminal_spawn or { "wezterm", "cli", "spawn", "--" }
end

function M.session_tabs()
  local ui = require("office").config().ui or {}
  return ui.session_tabs == true
end

function M._session_title(sess)
  local cfg = require("office").config()
  local actions = cfg.actions or {}
  local action = actions[sess.action] or actions[sess.agent]
  local label = (action and action.desc) or sess.agent or sess.action
  local t = sess.task_id and require("office.queue").get(sess.task_id)
  local d = (t and t.description) or sess.watcher or sess.task_id or "session"
  d = short(d, 48)
  return label and (label .. ": " .. d) or d
end

local function wezterm_panes(cb)
  require("office.util.system").run(
    { "wezterm", "cli", "list", "--format", "json" },
    { quiet = true },
    function(ok, stdout)
      local decoded_ok, panes = pcall(vim.json.decode, ok and stdout or "")
      cb((decoded_ok and type(panes) == "table") and panes or {})
    end
  )
end

local function focus_wezterm_pane(pane_id, tab_id)
  local sys = require("office.util.system")
  local function activate_pane()
    sys.run(
      { "wezterm", "cli", "activate-pane", "--pane-id", tostring(pane_id) },
      { quiet = true },
      function() end
    )
  end
  if tab_id == nil then
    return activate_pane()
  end
  sys.run(
    { "wezterm", "cli", "activate-tab", "--tab-id", tostring(tab_id) },
    { quiet = true },
    activate_pane
  )
end

--- Pop a session out into a REAL terminal tab (full shell), not an in-editor terminal.
--- tmux sessions open a new wezterm tab attached; wezterm panes just get focused.
function M.popout(sess)
  if not sess then
    return log.warn("no session")
  end
  local host = require("office.dispatch.hosts").get(sess.host)
  if not host then
    return log.warn("unknown host: " .. tostring(sess.host))
  end
  host.is_alive(sess.locator, function(alive)
    if not alive then
      require("office.state.registry").mark_stale(sess)
      log.warn("session is gone — marked stale")
      pcall(function()
        require("office.ui.office").render()
      end)
      return
    end
    -- A wezterm pane already lives in a tab; just focus it.
    if host.attach_mode == "oneshot" then
      require("office.util.system").run(
        host.attach_cmd(sess.locator),
        { quiet = true },
        function() end
      )
      return
    end
    -- A tmux session: focus its terminal tab if one is still open, else open a new one.
    local is_wezterm = terminal_spawn()[1] == "wezterm"
    local function spawn_tab()
      local argv = vim.list_extend(vim.deepcopy(terminal_spawn()), host.attach_cmd(sess.locator))
      require("office.util.system").run(argv, {}, function(ok, stdout)
        if not (ok and is_wezterm) then
          return
        end
        local pane = (stdout or ""):gsub("%s+$", "")
        sess.tab_pane = pane
        require("office.state.store").snapshot()
        require("office.util.system").run(
          { "wezterm", "cli", "set-tab-title", "--pane-id", pane, M._session_title(sess) },
          { quiet = true },
          function()
            wezterm_panes(function(panes)
              for _, p in ipairs(panes) do
                if tostring(p.pane_id) == pane then
                  return focus_wezterm_pane(pane, p.tab_id)
                end
              end
              focus_wezterm_pane(pane)
            end)
          end
        )
      end)
    end
    if not (is_wezterm and sess.tab_pane) then
      return spawn_tab()
    end
    wezterm_panes(function(panes)
      for _, p in ipairs(panes) do
        if tostring(p.pane_id) == tostring(sess.tab_pane) then
          return focus_wezterm_pane(p.pane_id, p.tab_id)
        end
      end
      sess.tab_pane = nil
      spawn_tab()
    end)
  end)
end

--- Terminate an arbitrary session object (from the Sessions pane): task, watcher, or
--- discovered. Kills the host session and drops it from the registry.
function M.kill_session(sess)
  if not sess then
    return log.warn("no session")
  end
  if sess.kind == "watcher" and sess.watcher then
    return require("office.watchers").stop(sess.watcher)
  end
  local host = require("office.dispatch.hosts").get(sess.host)
  local registry = require("office.state.registry")
  local function finish()
    registry.drop(sess, "terminated")
    if sess.task_id and sess.stage_tag then
      require("office.queue").clear_stage(sess.task_id, sess.stage_tag, function() end)
    end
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

--- Attach to the live session on a task (keymap `s` on the list).
function M.attach(id)
  local sess = require("office.state.registry").any_session_for_task(id)
  if not sess then
    return log.warn("no session on this task")
  end
  M.open_session(sess)
end

--- Terminate the live session on a task (no hard lock; operator may relaunch).
function M.terminate(id)
  local registry = require("office.state.registry")
  local sess = registry.for_task(id)
  if not sess then
    return log.warn("no live session on this task")
  end
  local host = require("office.dispatch.hosts").get(sess.host)
  local function finish()
    registry.terminate(id)
    if sess.stage_tag then
      require("office.queue").clear_stage(id, sess.stage_tag, function() end)
    end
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

return M
