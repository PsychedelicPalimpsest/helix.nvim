local state_mod = require("helix.state")
local movement_mod = require("helix.movement")
local select_mod = require("helix.select")
local operators_mod = require("helix.operators")
local search_mod = require("helix.search")
local textobjects_mod = require("helix.textobjects")
local insert_mod = require("helix.insert")
local render_mod = require("helix.render")
local modes_mod = require("helix.modes")

local M = {}

-- Every buffer-local mapping installed by setup_buffer, so disable() can
-- remove them again. Maps bufnr -> list of {mode, lhs}.
local buffer_maps = {}

local function track(bufnr, mode, lhs)
  local list = buffer_maps[bufnr]
  if not list then
    list = {}
    buffer_maps[bufnr] = list
  end
  table.insert(list, { mode = mode, lhs = lhs })
end

--- Remove all buffer-local mappings installed by setup_buffer.
function M.teardown_buffer(bufnr)
  bufnr = bufnr or vim.api.nvim_get_current_buf()
  for _, m in ipairs(buffer_maps[bufnr] or {}) do
    pcall(vim.keymap.del, m.mode, m.lhs, { buffer = bufnr })
  end
  buffer_maps[bufnr] = nil
end

-- Buffer-local keymaps setup
function M.setup_buffer(bufnr)
  bufnr = bufnr or vim.api.nvim_get_current_buf()
  buffer_maps[bufnr] = {}

  local function nmap(lhs, callback, desc)
    track(bufnr, { "n" }, lhs)
    vim.keymap.set({ "n" }, lhs, function()
      local s = state_mod.get_state(bufnr)
      local count = s.pending_count or 1
      local reg = s.pending_reg or s.register or '"'
      s.pending_count = nil
      s.pending_reg = nil
      callback(s, count, reg)
      render_mod.render(bufnr)
    end, { buffer = bufnr, silent = true, desc = desc })
  end

  -- Number count accumulation (1-9 starts, 0 continues)
  for digit = 1, 9 do
    track(bufnr, "n", tostring(digit))
    vim.keymap.set("n", tostring(digit), function()
      local s = state_mod.get_state(bufnr)
      if s.pending_count then
        s.pending_count = s.pending_count * 10 + digit
      else
        s.pending_count = digit
      end
    end, { buffer = bufnr, silent = true })
  end
  track(bufnr, "n", "0")
  vim.keymap.set("n", "0", function()
    local s = state_mod.get_state(bufnr)
    if s.pending_count then
      s.pending_count = s.pending_count * 10
    else
      -- 0 on its own acts like goto_line_start in some contexts, or 0
      movement_mod.goto_line_start(bufnr, s.mode == "select")
      render_mod.render(bufnr)
    end
  end, { buffer = bufnr, silent = true })

  -- Register selection (")
  nmap('"', function(s)
    local ch = vim.fn.getcharstr()
    s.pending_reg = ch
  end, "Select register")

  -- Movement keys
  nmap("h", function(s, count) movement_mod.move_char(bufnr, "left", count, s.mode == "select") end, "Move left")
  nmap("<Left>", function(s, count) movement_mod.move_char(bufnr, "left", count, s.mode == "select") end, "Move left")
  nmap("l", function(s, count) movement_mod.move_char(bufnr, "right", count, s.mode == "select") end, "Move right")
  nmap("<Right>", function(s, count) movement_mod.move_char(bufnr, "right", count, s.mode == "select") end, "Move right")
  nmap("j", function(s, count) movement_mod.move_line(bufnr, "down", count, s.mode == "select") end, "Move down")
  nmap("<Down>", function(s, count) movement_mod.move_line(bufnr, "down", count, s.mode == "select") end, "Move down")
  nmap("k", function(s, count) movement_mod.move_line(bufnr, "up", count, s.mode == "select") end, "Move up")
  nmap("<Up>", function(s, count) movement_mod.move_line(bufnr, "up", count, s.mode == "select") end, "Move up")

  -- Word motions
  nmap("w", function(s, count) movement_mod.move_word(bufnr, "next_word_start", count, s.mode == "select", false) end, "Move next word start")
  nmap("b", function(s, count) movement_mod.move_word(bufnr, "prev_word_start", count, s.mode == "select", false) end, "Move prev word start")
  nmap("e", function(s, count) movement_mod.move_word(bufnr, "next_word_end", count, s.mode == "select", false) end, "Move next word end")
  nmap("W", function(s, count) movement_mod.move_word(bufnr, "next_word_start", count, s.mode == "select", true) end, "Move next long word start")
  nmap("B", function(s, count) movement_mod.move_word(bufnr, "prev_word_start", count, s.mode == "select", true) end, "Move prev long word start")
  nmap("E", function(s, count) movement_mod.move_word(bufnr, "next_word_end", count, s.mode == "select", true) end, "Move next long word end")

  -- Character find motions
  nmap("f", function(s, count)
    local ch = vim.fn.getcharstr()
    movement_mod.find_char(bufnr, "forward", true, s.mode == "select", ch, count)
  end, "Find char forward")
  nmap("t", function(s, count)
    local ch = vim.fn.getcharstr()
    movement_mod.find_char(bufnr, "forward", false, s.mode == "select", ch, count)
  end, "Till char forward")
  nmap("F", function(s, count)
    local ch = vim.fn.getcharstr()
    movement_mod.find_char(bufnr, "backward", true, s.mode == "select", ch, count)
  end, "Find char backward")
  nmap("T", function(s, count)
    local ch = vim.fn.getcharstr()
    movement_mod.find_char(bufnr, "backward", false, s.mode == "select", ch, count)
  end, "Till char backward")
  nmap("<M-.>", function(s, count)
    if s.last_motion and s.last_motion.type == "find_char" then
      movement_mod.find_char(bufnr, s.last_motion.dir, s.last_motion.inclusive, s.mode == "select", s.last_motion.ch, count)
    end
  end, "Repeat last motion")

  -- Line and file bounds
  nmap("G", function(s, count) movement_mod.goto_line(bufnr, count, s.mode == "select") end, "Goto line")
  nmap("%", function() movement_mod.select_all(bufnr) end, "Select all")
  nmap("x", function(s, count) movement_mod.extend_line_below(bufnr, count) end, "Extend line below")
  nmap("X", function() movement_mod.extend_to_line_bounds(bufnr) end, "Extend to line bounds")
  nmap("<M-x>", function() movement_mod.shrink_to_line_bounds(bufnr) end, "Shrink to line bounds")

  -- Selection collapse, flip, primary
  nmap(";", function() select_mod.collapse_selection(bufnr) end, "Collapse selection")
  nmap("<M-;>", function() select_mod.flip_selections(bufnr) end, "Flip selections")
  nmap("<M-:>", function() select_mod.ensure_selections_forward(bufnr) end, "Ensure selections forward")
  nmap(",", function() select_mod.keep_primary_selection(bufnr) end, "Keep primary selection")
  nmap("<M-,>", function() select_mod.remove_primary_selection(bufnr) end, "Remove primary selection")
  nmap(")", function(s, count) select_mod.rotate_selections_forward(bufnr, count) end, "Rotate primary forward")
  nmap("(", function(s, count) select_mod.rotate_selections_backward(bufnr, count) end, "Rotate primary backward")
  nmap("<M-)>", function() select_mod.rotate_selection_contents(bufnr, "forward") end, "Rotate selection contents forward")
  nmap("<M-(>", function() select_mod.rotate_selection_contents(bufnr, "backward") end, "Rotate selection contents backward")

  -- Multicursor duplicate
  nmap("C", function(s, count) select_mod.copy_selection_on_line(bufnr, "next", count) end, "Add cursor below")
  nmap("<M-C>", function(s, count) select_mod.copy_selection_on_line(bufnr, "prev", count) end, "Add cursor above")

  -- Selection regex
  nmap("s", function()
    local pat = vim.fn.input({ prompt = "select: ", cancelreturn = "__CANCELLED__" })
    if pat ~= "__CANCELLED__" and #pat > 0 then
      select_mod.select_regex(bufnr, pat)
    end
  end, "Select regex inside selections")
  nmap("S", function()
    local pat = vim.fn.input({ prompt = "split: ", cancelreturn = "__CANCELLED__" })
    if pat ~= "__CANCELLED__" and #pat > 0 then
      select_mod.split_selection(bufnr, pat)
    end
  end, "Split selection on regex")
  nmap("<M-s>", function() select_mod.split_selection_on_newline(bufnr) end, "Split on newlines")
  nmap("&", function() select_mod.align_selections(bufnr) end, "Align selections")
  nmap("_", function() select_mod.trim_selections(bufnr) end, "Trim selections")
  nmap("K", function()
    local pat = vim.fn.input({ prompt = "keep: ", cancelreturn = "__CANCELLED__" })
    if pat ~= "__CANCELLED__" and #pat > 0 then
      select_mod.filter_selections(bufnr, pat, false)
    end
  end, "Keep matching selections")
  nmap("<M-K>", function()
    local pat = vim.fn.input({ prompt = "remove: ", cancelreturn = "__CANCELLED__" })
    if pat ~= "__CANCELLED__" and #pat > 0 then
      select_mod.filter_selections(bufnr, pat, true)
    end
  end, "Remove matching selections")

  -- Mode switches
  nmap("v", function(s)
    if s.mode == "select" then
      s.mode = "normal"
      return
    end
    -- Helix's select_mode makes end-of-document selections 1-width: an empty
    -- selection at the very end of the text grows one grapheme backwards. That
    -- end is Helix's empty final line, or the last line's end when the document
    -- has no final newline.
    local text_len = #state_mod.get_text(bufnr)
    for _, r in ipairs(s.ranges) do
      if state_mod.pos_eq(r.anchor, r.head)
        and state_mod.pos_to_offset(bufnr, r.head) == text_len then
        r.anchor = state_mod.prev_grapheme_pos(bufnr, r.anchor)
      end
    end
    s.mode = "select"
  end, "Toggle Select mode")
  -- Helix's Esc only exits select mode; in normal mode it does nothing.
  nmap("<Esc>", function(s)
    if s.mode == "select" then
      s.mode = "normal"
    end
  end, "Exit select mode")

  -- Insert entries
  nmap("i", function() insert_mod.enter_insert(bufnr, "i") end, "Insert before selection")
  nmap("a", function() insert_mod.enter_insert(bufnr, "a") end, "Append after selection")
  nmap("I", function() insert_mod.enter_insert(bufnr, "I") end, "Insert line start")
  nmap("A", function() insert_mod.enter_insert(bufnr, "A") end, "Insert line end")
  nmap("o", function() insert_mod.enter_insert(bufnr, "o") end, "Open below")
  nmap("O", function() insert_mod.enter_insert(bufnr, "O") end, "Open above")

  -- Operators
  nmap("d", function(s, _, reg) operators_mod.delete_selection(bufnr, true, reg) end, "Delete selection")
  nmap("<M-d>", function() operators_mod.delete_selection(bufnr, false, "_") end, "Delete without yanking")
  nmap("c", function(s, _, reg) operators_mod.change_selection(bufnr, true, reg) end, "Change selection")
  nmap("<M-c>", function() operators_mod.change_selection(bufnr, false, "_") end, "Change without yanking")
  nmap("y", function(s, _, reg) operators_mod.yank(bufnr, reg) end, "Yank selection")
  nmap("p", function(s, count, reg) operators_mod.paste(bufnr, "after", reg, count) end, "Paste after")
  nmap("P", function(s, count, reg) operators_mod.paste(bufnr, "before", reg, count) end, "Paste before")
  nmap("r", function()
    local ch = vim.fn.getcharstr()
    operators_mod.replace_char(bufnr, ch)
  end, "Replace char")
  nmap("R", function(s, _, reg) operators_mod.replace_with_yanked(bufnr, reg) end, "Replace with yanked")
  nmap("~", function() operators_mod.switch_case(bufnr, "toggle") end, "Toggle case")
  nmap("`", function() operators_mod.switch_case(bufnr, "lower") end, "Lower case")
  nmap("<M-`>", function() operators_mod.switch_case(bufnr, "upper") end, "Upper case")
  nmap(">", function(s, count) operators_mod.indent(bufnr, count, false) end, "Indent")
  nmap("<", function(s, count) operators_mod.indent(bufnr, count, true) end, "Unindent")
  nmap("J", function() operators_mod.join_selections(bufnr, false) end, "Join selections")
  nmap("<M-J>", function() operators_mod.join_selections(bufnr, true) end, "Join selections and select space")
  nmap("<C-a>", function(s, count) operators_mod.increment(bufnr, count) end, "Increment")
  nmap("<C-x>", function(s, count) operators_mod.increment(bufnr, -count) end, "Decrement")
  nmap(".", function(s, count) operators_mod.repeat_last_insert(bufnr, count) end, "Repeat last insert")
  nmap("|", function()
    local cmd = vim.fn.input({ prompt = "pipe: ", cancelreturn = "__CANCELLED__" })
    if cmd ~= "__CANCELLED__" and #cmd > 0 then
      operators_mod.shell_op(bufnr, "pipe", cmd)
    end
  end, "Pipe to shell")
  nmap("!", function()
    local cmd = vim.fn.input({ prompt = "insert-output: ", cancelreturn = "__CANCELLED__" })
    if cmd ~= "__CANCELLED__" and #cmd > 0 then
      operators_mod.shell_op(bufnr, "insert", cmd)
    end
  end, "Insert shell output")
  nmap("<M-!>", function()
    local cmd = vim.fn.input({ prompt = "append-output: ", cancelreturn = "__CANCELLED__" })
    if cmd ~= "__CANCELLED__" and #cmd > 0 then
      operators_mod.shell_op(bufnr, "append", cmd)
    end
  end, "Append shell output")
  nmap("$", function()
    local cmd = vim.fn.input({ prompt = "pipe-to: ", cancelreturn = "__CANCELLED__" })
    if cmd ~= "__CANCELLED__" and #cmd > 0 then
      operators_mod.shell_op(bufnr, "pipe_to", cmd)
    end
  end, "Pipe to shell ignoring output")

  -- Syntax tree expand / shrink
  nmap("<M-o>", function() select_mod.expand_selection(bufnr) end, "Expand selection")
  nmap("<M-i>", function() select_mod.shrink_selection(bufnr) end, "Shrink selection")

  -- Scrolling keys
  local function scroll_cmd(lhs, cmd, desc)
    track(bufnr, { "n" }, lhs)
    vim.keymap.set({ "n" }, lhs, function()
      local s = state_mod.get_state(bufnr)
      local extend = (s.mode == "select")
      vim.cmd("normal! " .. cmd)
      local win = vim.api.nvim_get_current_win()
      local cur = vim.api.nvim_win_get_cursor(win)
      local p = state_mod.pos_new(cur[1] - 1, cur[2])
      local primary = s.ranges[s.primary_index] or s.ranges[1]
      s.ranges = { state_mod.range_put_cursor(bufnr, primary, p, extend) }
      s.primary_index = 1
      render_mod.render(bufnr)
    end, { buffer = bufnr, silent = true, desc = desc })
  end

  scroll_cmd("<C-d>", "\x04", "Half page down")
  scroll_cmd("<C-u>", "\x15", "Half page up")
  scroll_cmd("<C-f>", "\x06", "Page down")
  scroll_cmd("<PageDown>", "\x06", "Page down")
  scroll_cmd("<C-b>", "\x02", "Page up")
  scroll_cmd("<PageUp>", "\x02", "Page up")

  -- Jumplist
  track(bufnr, { "n" }, "<C-s>")
  vim.keymap.set({ "n" }, "<C-s>", function()
    vim.cmd("normal! m'")
  end, { buffer = bufnr, silent = true, desc = "Save position to jumplist" })

  local function jump_cmd(lhs, cmd, desc)
    track(bufnr, { "n" }, lhs)
    vim.keymap.set({ "n" }, lhs, function()
      local s = state_mod.get_state(bufnr)
      vim.cmd("normal! " .. cmd)
      local win = vim.api.nvim_get_current_win()
      local cur = vim.api.nvim_win_get_cursor(win)
      local p = state_mod.pos_new(cur[1] - 1, cur[2])
      s.ranges = { state_mod.range_point(bufnr, p) }
      s.primary_index = 1
      s.mode = "normal"
      render_mod.render(bufnr)
    end, { buffer = bufnr, silent = true, desc = desc })
  end

  jump_cmd("<C-o>", "\x0f", "Jump backward in jumplist")
  jump_cmd("<C-i>", "\t", "Jump forward in jumplist")

  -- Comment toggle
  track(bufnr, { "n" }, "<C-c>")
  vim.keymap.set({ "n" }, "<C-c>", function()
    pcall(vim.cmd, "normal gcc")
    local s = state_mod.get_state(bufnr)
    render_mod.render(bufnr)
  end, { buffer = bufnr, silent = true, desc = "Toggle line comment" })

  -- Search
  nmap("/", function() search_mod.search_prompt(bufnr, "forward") end, "Search forward")
  nmap("?", function() search_mod.search_prompt(bufnr, "backward") end, "Search backward")
  nmap("n", function(s, count) search_mod.search_next_or_prev(bufnr, "forward", count, s.mode == "select") end, "Search next")
  nmap("N", function(s, count) search_mod.search_next_or_prev(bufnr, "backward", count, s.mode == "select") end, "Search prev")
  nmap("*", function() search_mod.search_selection(bufnr, true) end, "Search selection word")
  nmap("<M-*>", function() search_mod.search_selection(bufnr, false) end, "Search selection exact")

  -- Undo / Redo
  nmap("u", function()
    pcall(vim.cmd, "undo")
    local win = vim.api.nvim_get_current_win()
    local cur = vim.api.nvim_win_get_cursor(win)
    local p = state_mod.pos_new(cur[1] - 1, cur[2])
    local s = state_mod.get_state(bufnr)
    s.ranges = { state_mod.range_point(bufnr, p) }
    s.primary_index = 1
  end, "Undo")
  nmap("U", function()
    pcall(vim.cmd, "redo")
    local win = vim.api.nvim_get_current_win()
    local cur = vim.api.nvim_win_get_cursor(win)
    local p = state_mod.pos_new(cur[1] - 1, cur[2])
    local s = state_mod.get_state(bufnr)
    s.ranges = { state_mod.range_point(bufnr, p) }
    s.primary_index = 1
  end, "Redo")

  -- Minor submodes
  nmap("g", function(s, count)
    local next_k = vim.fn.getcharstr()
    modes_mod.handle_goto(bufnr, next_k, count, s.mode == "select")
  end, "Goto mode")
  nmap("m", function(s, count)
    local next_k = vim.fn.getcharstr()
    modes_mod.handle_match(bufnr, next_k, count)
  end, "Match mode")
  nmap("z", function()
    local next_k = vim.fn.getcharstr()
    modes_mod.handle_view(bufnr, next_k)
  end, "View mode")
  nmap("[", function(s, count)
    local next_k = vim.fn.getcharstr()
    modes_mod.handle_unimpaired(bufnr, "[", next_k, count)
  end, "Left bracket")
  nmap("]", function(s, count)
    local next_k = vim.fn.getcharstr()
    modes_mod.handle_unimpaired(bufnr, "]", next_k, count)
  end, "Right bracket")
  nmap("<Space>", function()
    local next_k = vim.fn.getcharstr()
    modes_mod.handle_space(bufnr, next_k)
  end, "Space mode")

  -- Window mode (Ctrl-w)
  nmap("<C-w>v", function() vim.cmd("vsplit") end, "Vertical split")
  nmap("<C-w>s", function() vim.cmd("split") end, "Horizontal split")
  nmap("<C-w>h", function() vim.cmd("wincmd h") end, "Window left")
  nmap("<C-w>j", function() vim.cmd("wincmd j") end, "Window down")
  nmap("<C-w>k", function() vim.cmd("wincmd k") end, "Window up")
  nmap("<C-w>l", function() vim.cmd("wincmd l") end, "Window right")
  nmap("<C-w>q", function() vim.cmd("close") end, "Close window")
  nmap("<C-w>o", function() vim.cmd("only") end, "Only window")

  -- Insert mode bindings
  track(bufnr, "i", "<Esc>")
  vim.keymap.set("i", "<Esc>", function()
    insert_mod.exit_insert(bufnr)
  end, { buffer = bufnr, silent = true, desc = "Exit insert mode" })
end

return M
