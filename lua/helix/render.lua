local state_mod = require("helix.state")

local M = {}

local ns = vim.api.nvim_create_namespace("helix_selections")

-- Setup highlight groups. `overrides` maps short names (selection,
-- primary_selection, secondary_cursor, secondary_cursor_insert) or full
-- highlight group names to attribute tables; explicit overrides always win.
function M.setup_highlights(overrides)
  vim.api.nvim_set_hl(0, "HelixSelection", { default = true, bg = "#33467C" })
  vim.api.nvim_set_hl(0, "HelixPrimarySelection", { default = true, bg = "#3e529a" })
  vim.api.nvim_set_hl(0, "HelixSecondaryCursor", { default = true, bg = "#ff9e64", fg = "#1a1b26", bold = true })
  vim.api.nvim_set_hl(0, "HelixSecondaryCursorInsert", { default = true, bg = "#7aa2f7", fg = "#1a1b26", bold = true })
  local aliases = {
    selection = "HelixSelection",
    primary_selection = "HelixPrimarySelection",
    secondary_cursor = "HelixSecondaryCursor",
    secondary_cursor_insert = "HelixSecondaryCursorInsert",
  }
  for name, spec in pairs(overrides or {}) do
    vim.api.nvim_set_hl(0, aliases[name] or name, spec)
  end
end

function M.render(bufnr, win)
  bufnr = bufnr or vim.api.nvim_get_current_buf()
  win = win or vim.api.nvim_get_current_win()
  if not vim.api.nvim_buf_is_valid(bufnr) then return end

  local s = state_mod.get_state(bufnr)
  vim.api.nvim_buf_clear_namespace(bufnr, ns, 0, -1)

  local line_count = vim.api.nvim_buf_line_count(bufnr)
  if line_count == 0 then return end

  for i, range in ipairs(s.ranges) do
    local is_primary = (i == s.primary_index)
    local from_pos = state_mod.range_from(range)
    local to_pos = state_mod.range_to(range)
    local cursor_pos = state_mod.range_cursor(bufnr, range)

    -- If range spans more than 1 point, draw selection highlight
    if state_mod.pos_cmp(from_pos, to_pos) ~= 0 then
      local hl_group = is_primary and "HelixPrimarySelection" or "HelixSelection"
      local end_row = math.min(to_pos.row, line_count - 1)
      local start_row = math.min(from_pos.row, line_count - 1)

      pcall(vim.api.nvim_buf_set_extmark, bufnr, ns, start_row, from_pos.col, {
        end_row = end_row,
        end_col = to_pos.col,
        hl_group = hl_group,
        priority = is_primary and 110 or 100,
        strict = false,
      })
    end

    -- Draw secondary cursors
    if not is_primary then
      local r = math.min(cursor_pos.row, line_count - 1)
      local lines = vim.api.nvim_buf_get_lines(bufnr, r, r + 1, false)
      local line = lines[1] or ""
      local c = math.min(cursor_pos.col, #line)

      local hl = (s.mode == "insert") and "HelixSecondaryCursorInsert" or "HelixSecondaryCursor"
      if c < #line then
        pcall(vim.api.nvim_buf_set_extmark, bufnr, ns, r, c, {
          end_row = r,
          end_col = c + 1,
          hl_group = hl,
          priority = 200,
          strict = false,
        })
      else
        -- Virtual cursor at end of line
        pcall(vim.api.nvim_buf_set_extmark, bufnr, ns, r, c, {
          virt_text = { { " ", hl } },
          virt_text_pos = "overlay",
          priority = 200,
          strict = false,
        })
      end
    end
  end

  -- Position primary hardware cursor
  local primary = s.ranges[s.primary_index] or s.ranges[1]
  if primary and win and vim.api.nvim_win_is_valid(win) then
    -- Helix's empty final line is not a real Neovim line; show the cursor on
    -- the end of the last line instead.
    local cur = state_mod.pos_for_buf(bufnr, state_mod.range_cursor(bufnr, primary))
    local r = math.min(cur.row + 1, line_count)
    local lines = vim.api.nvim_buf_get_lines(bufnr, cur.row, cur.row + 1, false)
    local line = lines[1] or ""
    -- Normal mode shows a block cursor, so it sits on the last grapheme. In
    -- insert mode the cursor may sit one past the end of the line.
    local max_col = (s.mode == "insert") and #line or math.max(0, #line - 1)
    local c = math.max(0, math.min(cur.col, max_col))
    pcall(vim.api.nvim_win_set_cursor, win, { r, c })
  end
end

return M
