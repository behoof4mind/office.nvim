-- T024 (Constitution VI, FR-015/FR-024): assert NOTHING under lua/office/ performs an outward
-- send/post/merge. This is a hard gate — the plugin may open drafts and spawn sessions only.
-- Comment lines are stripped so our own "never send/post/merge" notes don't trip the scan.

local FORBIDDEN = {
  "slack_send",
  "send_message",
  "post_message",
  "create_comment",
  "add_comment",
  "post_comment",
  "merge_pull_request",
  "gh pr merge",
  "octo pr merge",
  ":Merge",
}

local function office_lua_root()
  -- Neovim loads modules via its rtp loader (not package.path), so resolve through rtp.
  local initp = vim.api.nvim_get_runtime_file("lua/office/init.lua", false)[1]
  assert(initp, "office not found on runtimepath")
  -- initp = <root>/lua/office/init.lua -> strip init.lua, office, lua
  return vim.fn.fnamemodify(initp, ":p:h:h:h")
end

local function strip_comments(src)
  local out = {}
  for line in (src .. "\n"):gmatch("(.-)\n") do
    out[#out + 1] = line:gsub("%-%-.*$", "")
  end
  return table.concat(out, "\n")
end

describe("safety: draft-only (Principle VI)", function()
  it("contains no outward send/post/merge calls in lua/office/", function()
    local root = office_lua_root()
    local files = vim.fn.glob(root .. "/lua/office/**/*.lua", true, true)
    assert.is_true(#files > 0, "expected to scan some source files")

    local offences = {}
    for _, f in ipairs(files) do
      local fd = io.open(f, "r")
      if fd then
        local code = strip_comments(fd:read("*a") or "")
        fd:close()
        for _, pat in ipairs(FORBIDDEN) do
          if code:find(pat, 1, true) then
            offences[#offences + 1] = ("%s -> %s"):format(vim.fn.fnamemodify(f, ":t"), pat)
          end
        end
      end
    end

    assert.is_true(
      #offences == 0,
      "forbidden outward calls found: " .. table.concat(offences, ", ")
    )
  end)
end)
