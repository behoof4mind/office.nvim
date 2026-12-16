-- User commands for office.nvim (contracts/public-api.md). Loaded once by Neovim.
if vim.g.loaded_office then
  return
end
vim.g.loaded_office = true

local function office()
  return require("office")
end

vim.api.nvim_create_user_command("Office", function(cmd)
  local args = cmd.fargs
  local sub = args[1]
  if not sub or sub == "open" then
    office().open()
  elseif sub == "toggle" then
    office().toggle()
  elseif sub == "find" then
    office().find()
  elseif sub == "chief" then
    office().chief()
  elseif sub == "refresh" then
    office().refresh()
  elseif sub == "sync" then
    office().sync()
  elseif sub == "watchers" then
    require("office.watchers").list_status()
  elseif sub == "watch" then
    local a2, a3 = args[2], args[3]
    -- `:Office watch toggle` (no name) → toggle the whole fleet: start all if all stopped,
    -- else stop all. Per-watcher control still needs a name: `:Office watch <name> start|stop`.
    if a2 == "toggle" and not a3 then
      office().watchers.toggle_all()
      return
    end
    local name, action = a2, a3 or "start"
    if not name then
      vim.notify(
        "[office] usage: :Office watch <name> start|stop|restart|toggle|inspect"
          .. "  |  :Office watch toggle  (toggle all watchers)",
        vim.log.levels.WARN
      )
      return
    end
    local ctl = office().watchers[action]
    if ctl then
      ctl(name)
    else
      vim.notify("[office] unknown watcher action: " .. action, vim.log.levels.WARN)
    end
  else
    vim.notify("[office] unknown subcommand: " .. sub, vim.log.levels.WARN)
  end
end, {
  nargs = "*",
  desc = "office.nvim cockpit",
  complete = function(_, line)
    local subs = { "open", "toggle", "find", "chief", "refresh", "sync", "watchers", "watch" }
    local tail = line:match("Office%s+(%S*)$")
    if not tail then
      return subs
    end
    return vim.tbl_filter(function(s)
      return s:find(tail, 1, true) == 1
    end, subs)
  end,
})

-- Register the health check under the `office` name for :checkhealth office.
