-- Clean lazygit/k9s aesthetic (FR-001h, research.md R10). Default look uses COLORED UNICODE
-- (renders in any font — no nerd-font / devicons dependency); nerd glyphs are opt-in via
-- profile.ui.icons. Highlight groups LINK to the active colorscheme so the cockpit matches
-- the user's theme, and can be overridden from profile.ui.highlights.
local M = {}

-- office group -> default colorscheme group it links to.
local DEFAULT_LINKS = {
  OfficeHeader = "Title",
  OfficeBorder = "Comment", -- muted box border
  OfficeBorderActive = "Function", -- accent border of the focused pane (lazygit-style)
  OfficeCursorLine = "CursorLine",
  OfficeKeyHint = "Comment",
  OfficeCount = "Special",
  OfficePrioH = "DiagnosticError",
  OfficePrioM = "DiagnosticWarn",
  OfficePrioL = "Comment",
  OfficeProject = "Function",
  OfficeEpic = "Title",
  OfficeIdle = "Comment",
  OfficeActive = "DiagnosticWarn",
  OfficeReviewing = "DiagnosticInfo",
  OfficeImplementing = "Special",
  OfficePrOpen = "DiagnosticOk",
  OfficeBlocked = "DiagnosticError",
  OfficeStale = "Comment",
  OfficeLiving = "DiagnosticOk",
  OfficeAttention = "DiagnosticError",
  OfficeNote = "Comment",
}

-- stage -> { unicode, nerd, hl }
local STAGE_STYLE = {
  idle = { u = "○", nerd = "", hl = "OfficeIdle" },
  active = { u = "●", nerd = "", hl = "OfficeActive" },
  reviewing = { u = "◐", nerd = "", hl = "OfficeReviewing" },
  implementing = { u = "◑", nerd = "", hl = "OfficeImplementing" },
  ["pr-open"] = { u = "◆", nerd = "", hl = "OfficePrOpen" },
  blocked = { u = "■", nerd = "", hl = "OfficeBlocked" },
}

local STATUS_STYLE = {
  living = { u = "●", nerd = "", hl = "OfficeLiving" },
  pending = { u = "◌", nerd = "", hl = "OfficeKeyHint" },
  stale = { u = "○", nerd = "", hl = "OfficeStale" },
  completed = { u = "✓", nerd = "", hl = "OfficeKeyHint" },
  terminated = { u = "×", nerd = "", hl = "OfficeStale" },
}

M._icons = false
M._border = "rounded"

--- Apply highlight links + resolve icon/border settings from profile.ui.
function M.setup(ui)
  ui = ui or {}
  local overrides = ui.highlights or {}
  for group, link in pairs(DEFAULT_LINKS) do
    vim.api.nvim_set_hl(0, group, { link = overrides[group] or link, default = true })
  end
  -- Nerd glyphs only when explicitly asked (profile.ui.icons) or LazyVim says a nerd font
  -- is present. Otherwise the colored-unicode default (works everywhere).
  M._icons = ui.icons == true or (ui.icons ~= false and vim.g.have_nerd_font == true)
  M._border = ui.border or "rounded"
end

function M.border()
  return M._border
end

local function glyph(style)
  return (M._icons and style.nerd ~= "") and style.nerd or style.u
end

--- Stage marker { text, hl }.
function M.stage_marker(stage)
  local s = STAGE_STYLE[stage] or STAGE_STYLE.idle
  return { text = glyph(s), hl = s.hl }
end

--- Session status marker { text, hl }.
function M.status_marker(status)
  local s = STATUS_STYLE[status] or STATUS_STYLE.pending
  return { text = glyph(s), hl = s.hl }
end

--- Marker for a session whose task needs the operator's attention.
function M.attention_marker()
  return { text = M._icons and "" or "!", hl = "OfficeAttention" }
end

-- Chief status: icon + label + highlight by state.
local CHIEF_STYLE = {
  off = { u = "·", nerd = "", hl = "OfficeKeyHint", label = "chief off" },
  idle = { u = "○", nerd = "", hl = "OfficeIdle", label = "chief idle" },
  working = { u = "◐", nerd = "", hl = "OfficeActive", label = "chief working" },
  waiting = { u = "⚑", nerd = "", hl = "OfficeAttention", label = "chief needs you" },
}

--- Chief status marker { text, hl, label } for the command bar.
function M.chief_marker(state)
  local s = CHIEF_STYLE[state] or CHIEF_STYLE.off
  return { text = glyph(s), hl = s.hl, label = s.label }
end

--- Priority badge { text, hl } — padded to a fixed width for column alignment.
function M.priority_badge(priority)
  local map = { H = "OfficePrioH", M = "OfficePrioM", L = "OfficePrioL" }
  if priority and map[priority] then
    return { text = priority, hl = map[priority] }
  end
  return { text = "·", hl = "OfficeKeyHint" }
end

--- Render a bottom keybind-hint line from a list of {key, label} pairs.
function M.keyhint(pairs_list)
  local parts = {}
  for _, kv in ipairs(pairs_list) do
    parts[#parts + 1] = kv[1] .. " " .. kv[2]
  end
  return "  " .. table.concat(parts, "   ")
end

return M
