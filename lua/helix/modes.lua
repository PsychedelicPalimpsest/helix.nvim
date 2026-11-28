local state_mod = require("helix.state")
local movement_mod = require("helix.movement")
local select_mod = require("helix.select")
local operators_mod = require("helix.operators")
local search_mod = require("helix.search")
local textobjects_mod = require("helix.textobjects")
local insert_mod = require("helix.insert")
local render_mod = require("helix.render")

local M = {}

-- Dispatcher that handles counts, registers, modes, and actions
function M.execute_action(bufnr, action_fn)
  bufnr = bufnr or vim.api.nvim_get_current_buf()
  local s = state_mod.get_state(bufnr)
  local count = s.pending_count or 1
  local reg = s.pending_reg or s.register or '"'

  -- Reset pending count and reg after consuming
  s.pending_count = nil
  s.pending_reg = nil

  action_fn(bufnr, count, reg, s.mode == "select")
  render_mod.render(bufnr)
end

-- Minor mode helpers
function M.handle_goto(bufnr, key, count, extend)
  local s = state_mod.get_state(bufnr)
  s.submode = nil
  if key == "g" then
    if count and count > 1 then
      movement_mod.goto_line(bufnr, count, extend)
    else
      movement_mod.goto_file_start(bufnr, extend)
    end
  elseif key == "e" then
    movement_mod.goto_file_end(bufnr, extend)
  elseif key == "h" then
    movement_mod.goto_line_start(bufnr, extend)
  elseif key == "l" then
    movement_mod.goto_line_end(bufnr, extend)
  elseif key == "s" then
    movement_mod.goto_first_nonwhitespace(bufnr, extend)
  elseif key == "|" then
    movement_mod.goto_column(bufnr, count or 1, extend)
  elseif key == "d" then
    pcall(vim.lsp.buf.definition)
  elseif key == "y" then
    pcall(vim.lsp.buf.type_definition)
  elseif key == "r" then
    pcall(vim.lsp.buf.references)
  elseif key == "i" then
    pcall(vim.lsp.buf.implementation)
  elseif key == "n" then
    pcall(vim.cmd, "bnext")
    bufnr = vim.api.nvim_get_current_buf()
  elseif key == "p" then
    pcall(vim.cmd, "bprev")
    bufnr = vim.api.nvim_get_current_buf()
  elseif key == "t" then
    local top_line = vim.fn.line("w0")
    local target = state_mod.pos_new(math.max(0, top_line - 1), 0)
    local new_ranges = {}
    for _, r in ipairs(s.ranges) do
      table.insert(new_ranges, state_mod.range_put_cursor(bufnr, r, target, extend))
    end
    s.ranges, s.primary_index = state_mod.normalize_selection(bufnr, new_ranges, s.primary_index)
  elseif key == "c" then
    local top_line = vim.fn.line("w0")
    local bot_line = vim.fn.line("w$")
    local center_line = math.floor((top_line + bot_line) / 2)
    local target = state_mod.pos_new(math.max(0, center_line - 1), 0)
    local new_ranges = {}
    for _, r in ipairs(s.ranges) do
      table.insert(new_ranges, state_mod.range_put_cursor(bufnr, r, target, extend))
    end
    s.ranges, s.primary_index = state_mod.normalize_selection(bufnr, new_ranges, s.primary_index)
  elseif key == "b" then
    local bot_line = vim.fn.line("w$")
    local target = state_mod.pos_new(math.max(0, bot_line - 1), 0)
    local new_ranges = {}
    for _, r in ipairs(s.ranges) do
      table.insert(new_ranges, state_mod.range_put_cursor(bufnr, r, target, extend))
    end
    s.ranges, s.primary_index = state_mod.normalize_selection(bufnr, new_ranges, s.primary_index)
  elseif key == "a" then
    pcall(vim.cmd, "b#")
    bufnr = vim.api.nvim_get_current_buf()
  elseif key == "." then
    pcall(vim.cmd, "normal! `.")
    local win = vim.api.nvim_get_current_win()
    local cur = vim.api.nvim_win_get_cursor(win)
    local target = state_mod.pos_new(cur[1] - 1, cur[2])
    local new_ranges = {}
    for _, r in ipairs(s.ranges) do
      table.insert(new_ranges, state_mod.range_put_cursor(bufnr, r, target, extend))
    end
    s.ranges, s.primary_index = state_mod.normalize_selection(bufnr, new_ranges, s.primary_index)
  elseif key == "j" then
    vim.cmd("normal! gj")
    local win = vim.api.nvim_get_current_win()
    local cur = vim.api.nvim_win_get_cursor(win)
    local target = state_mod.pos_new(cur[1] - 1, cur[2])
    local new_ranges = {}
    for _, r in ipairs(s.ranges) do
      table.insert(new_ranges, state_mod.range_put_cursor(bufnr, r, target, extend))
    end
    s.ranges, s.primary_index = state_mod.normalize_selection(bufnr, new_ranges, s.primary_index)
  elseif key == "k" then
    vim.cmd("normal! gk")
    local win = vim.api.nvim_get_current_win()
    local cur = vim.api.nvim_win_get_cursor(win)
    local target = state_mod.pos_new(cur[1] - 1, cur[2])
    local new_ranges = {}
    for _, r in ipairs(s.ranges) do
      table.insert(new_ranges, state_mod.range_put_cursor(bufnr, r, target, extend))
    end
    s.ranges, s.primary_index = state_mod.normalize_selection(bufnr, new_ranges, s.primary_index)
  elseif key == "w" then
    if pcall(require, "flash") then
      pcall(require("flash").jump)
    elseif pcall(require, "leap") then
      pcall(require("leap").leap, { target_windows = { vim.api.nvim_get_current_win() } })
    end
  end
  render_mod.render(bufnr)
end

function M.handle_match(bufnr, key, count)
  local s = state_mod.get_state(bufnr)
  s.submode = nil
  if key == "m" then
    textobjects_mod.match_brackets(bufnr)
  elseif key == "s" then
    -- Surround add
    local ch = vim.fn.getcharstr()
    textobjects_mod.surround_add(bufnr, ch)
  elseif key == "d" then
    -- Surround delete
    local ch = vim.fn.getcharstr()
    textobjects_mod.surround_delete(bufnr, ch)
  elseif key == "r" then
    -- Surround replace
    local from_ch = vim.fn.getcharstr()
    local to_ch = vim.fn.getcharstr()
    textobjects_mod.surround_replace(bufnr, from_ch, to_ch)
  elseif key == "i" or key == "a" then
    local obj_type = (key == "i") and "inside" or "around"
    local ch = vim.fn.getcharstr()
    textobjects_mod.select_textobject(bufnr, obj_type, ch)
  end
  render_mod.render(bufnr)
end

function M.handle_view(bufnr, key)
  local s = state_mod.get_state(bufnr)
  s.submode = nil
  if key == "z" or key == "c" then
    vim.cmd("normal! zz")
  elseif key == "t" then
    vim.cmd("normal! zt")
  elseif key == "b" then
    vim.cmd("normal! zb")
  elseif key == "j" then
    vim.cmd("normal! \x05") -- Ctrl-e scroll down
  elseif key == "k" then
    vim.cmd("normal! \x19") -- Ctrl-y scroll up
  end
  render_mod.render(bufnr)
end

function M.handle_unimpaired(bufnr, bracket, key, count)
  local s = state_mod.get_state(bufnr)
  s.submode = nil
  local dir = (bracket == "]") and "next" or "prev"
  if key == "p" then
    movement_mod.goto_paragraph(bufnr, dir, count or 1, s.mode == "select")
  elseif key == "d" then
    if dir == "next" then
      pcall(vim.diagnostic.goto_next)
    else
      pcall(vim.diagnostic.goto_prev)
    end
  elseif key == " " or key == "space" then
    -- Add newline above/below without leaving normal mode
    local lines = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)
    local cur = state_mod.range_cursor(bufnr, s.ranges[s.primary_index] or s.ranges[1])
    local target_row = (dir == "next") and (cur.row + 1) or cur.row
    table.insert(lines, target_row + 1, "")
    vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, lines)
  end
  render_mod.render(bufnr)
end

function M.handle_space(bufnr, key)
  local s = state_mod.get_state(bufnr)
  s.submode = nil
  if key == "y" then
    operators_mod.yank(bufnr, "+")
  elseif key == "p" then
    operators_mod.paste(bufnr, "after", "+", 1)
  elseif key == "P" then
    operators_mod.paste(bufnr, "before", "+", 1)
  elseif key == "R" then
    operators_mod.replace_with_yanked(bufnr, "+")
  elseif key == "k" then
    pcall(vim.lsp.buf.hover)
  elseif key == "r" then
    pcall(vim.lsp.buf.rename)
  elseif key == "a" then
    pcall(vim.lsp.buf.code_action)
  elseif key == "f" then
    if pcall(require, "telescope.builtin") then
      require("telescope.builtin").find_files()
    else
      pcall(vim.cmd, "find *")
    end
  elseif key == "b" then
    if pcall(require, "telescope.builtin") then
      require("telescope.builtin").buffers()
    else
      pcall(vim.cmd, "buffers")
    end
  elseif key == "/" then
    if pcall(require, "telescope.builtin") then
      require("telescope.builtin").live_grep()
    end
  elseif key == "c" then
    -- Toggle comments
    pcall(vim.cmd, "normal gcc")
  end
  render_mod.render(bufnr)
end

return M
