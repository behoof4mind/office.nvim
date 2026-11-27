-- Luacheck config for office.nvim (Neovim Lua plugin)
std = "lua51"
cache = true
codes = true

globals = {
  "vim",
}

read_globals = {
  "vim",
}

-- Test files use plenary's busted-style globals
files["tests/"] = {
  read_globals = { "describe", "it", "before_each", "after_each", "assert", "pending" },
}

exclude_files = {
  ".tests/",
}

ignore = {
  "212", -- unused argument (common in adapter stubs / callbacks)
  "122", -- setting read-only field of global vim (we set vim.g sparingly)
}

max_line_length = 120
