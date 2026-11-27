-- Minimal init for headless plenary.busted runs.
--   nvim --headless -c "PlenaryBustedDirectory tests/ {minimal_init='tests/minimal_init.lua'}" -c qa
--
-- Puts this plugin on the runtimepath and locates plenary.nvim. Set OFFICE_PLENARY_DIR to
-- override where plenary is found (defaults to a few common plugin-manager locations).

local function first_existing(paths)
  for _, p in ipairs(paths) do
    if p and vim.fn.isdirectory(vim.fn.expand(p)) == 1 then
      return vim.fn.expand(p)
    end
  end
  return nil
end

-- This file lives in tests/, so the plugin root is its parent's parent.
local this = debug.getinfo(1, "S").source:sub(2)
local plugin_root = vim.fn.fnamemodify(this, ":p:h:h")
vim.opt.runtimepath:prepend(plugin_root)

-- Make repo-root modules (e.g. tests.fakes.*) requireable.
package.path = table.concat({
  plugin_root .. "/?.lua",
  plugin_root .. "/?/init.lua",
  package.path,
}, ";")

-- Build candidates WITHOUT nil holes (a leading nil would stop ipairs early).
local candidates = {}
local env_dir = os.getenv("OFFICE_PLENARY_DIR")
if env_dir and env_dir ~= "" then
  candidates[#candidates + 1] = env_dir
end
vim.list_extend(candidates, {
  vim.fn.stdpath("data") .. "/lazy/plenary.nvim",
  vim.fn.stdpath("data") .. "/site/pack/vendor/start/plenary.nvim",
  vim.fn.stdpath("data") .. "/site/pack/packer/start/plenary.nvim",
  "~/.local/share/nvim/lazy/plenary.nvim",
})

local plenary = first_existing(candidates)

if plenary then
  vim.opt.runtimepath:prepend(plenary)
else
  io.stderr:write(
    "[office.nvim tests] plenary.nvim not found. Set OFFICE_PLENARY_DIR to its path.\n"
  )
end

vim.cmd("runtime plugin/plenary.vim")
