local char_mod = require("helix.char")
local state_mod = require("helix.state")
local indent_mod = require("helix.indent")

local M = {}

-- Character category boundary check
local function is_word_boundary(a, b)
  return char_mod.categorize(a) ~= char_mod.categorize(b)
end

local function is_long_word_boundary(a, b)
  local cat_a = char_mod.categorize(a)
  local cat_b = char_mod.categorize(b)
  local a_is_non_ws = (cat_a == char_mod.CATEGORY.WORD or cat_a == char_mod.CATEGORY.PUNCTUATION)
  local b_is_non_ws = (cat_b == char_mod.CATEGORY.WORD or cat_b == char_mod.CATEGORY.PUNCTUATION)
  if a_is_non_ws and b_is_non_ws then
    return false
  end
  return cat_a ~= cat_b
end

local function reached_target(target, prev_ch, next_ch, long)
  local bnd = nil
  if long then
    bnd = is_long_word_boundary(prev_ch, next_ch)
  else
    bnd = is_word_boundary(prev_ch, next_ch)
  end

  if target == "next_word_start" or target == "prev_word_end" then
    return bnd and (char_mod.is_eol(next_ch) or not char_mod.is_whitespace(next_ch))
  elseif target == "next_word_end" or target == "prev_word_start" then
    return bnd and (not char_mod.is_whitespace(prev_ch) or char_mod.is_eol(next_ch))
  end
  return false
end

-- Full buffer word step matching Helix CharHelpers::range_to_target
local function word_step_forward(buf_text, start_anchor, start_head, target, long)
  local len = #buf_text
  if start_head >= len then
    return start_anchor, start_head
  end

  local anchor = start_anchor
  local head = start_head
  local prev_ch = nil
  if head > 0 then
    local _, l, p = char_mod.prev_char_at(buf_text, head)
    prev_ch = string.sub(buf_text, p + 1, p + l)
  end

  -- Skip initial newline characters
  while head < len do
    local ch, l = char_mod.char_at(buf_text, head)
    if char_mod.is_eol(ch) then
      prev_ch = ch
      head = head + l
    else
      break
    end
  end
  if prev_ch and char_mod.is_eol(prev_ch) then
    anchor = head
  end

  local head_start = head
  while head < len do
    local next_ch, l = char_mod.char_at(buf_text, head)
    if prev_ch == nil or reached_target(target, prev_ch, next_ch, long) then
      if head == head_start then
        anchor = head
      else
        break
      end
    end
    prev_ch = next_ch
    head = head + l
  end

  return anchor, head
end

local function word_step_backward(buf_text, start_anchor, start_head, target, long)
  if start_head <= 0 then
    return start_anchor, 0
  end

  local anchor = start_anchor
  local head = start_head
  local prev_ch = nil
  if head < #buf_text then
    local ch, l = char_mod.char_at(buf_text, head)
    prev_ch = ch
  end

  -- Skip initial newlines backwards
  while head > 0 do
    local _, l, p = char_mod.prev_char_at(buf_text, head)
    local ch = string.sub(buf_text, p + 1, p + l)
    if char_mod.is_eol(ch) then
      prev_ch = ch
      head = p
    else
      break
    end
  end
  if prev_ch and char_mod.is_eol(prev_ch) then
    anchor = head
  end

  local head_start = head
  while head > 0 do
    local _, l, prev_idx = char_mod.prev_char_at(buf_text, head)
    local next_ch = string.sub(buf_text, prev_idx + 1, prev_idx + l)

    -- `prev_ch` is the character the motion is coming from (higher offset) and
    -- `next_ch` the candidate, matching Helix's range_to_target argument order.
    if prev_ch == nil or reached_target(target, prev_ch, next_ch, long) then
      if head == head_start then
        anchor = head
      else
        break
      end
    end
    prev_ch = next_ch
    head = prev_idx
  end

  return anchor, head
end

function M.get_buffer_text(bufnr)
  return state_mod.get_text(bufnr)
end

-- Word movement for a single range matching Helix movement::word_move
function M.move_range_word(bufnr, range, target, count, extend, long)
  local buf_text = M.get_buffer_text(bufnr)
  local is_prev = (target == "prev_word_start" or target == "prev_word_end")
  local anchor_offset = state_mod.pos_to_offset(bufnr, range.anchor)
  local head_offset = state_mod.pos_to_offset(bufnr, range.head)

  if (is_prev and head_offset == 0) or (not is_prev and head_offset >= #buf_text) then
    return range
  end

  -- Prepare start range according to Helix movement::word_move
  local head_pos = state_mod.offset_to_pos(bufnr, head_offset)
  local function prev_off()
    return state_mod.pos_to_offset(bufnr, state_mod.prev_grapheme_pos(bufnr, head_pos))
  end
  local function next_off()
    return state_mod.pos_to_offset(bufnr, state_mod.next_grapheme_pos(bufnr, head_pos))
  end

  local cur_anchor = nil
  local cur_head = nil
  if is_prev then
    if anchor_offset < head_offset then
      cur_anchor = head_offset
      cur_head = prev_off()
    else
      cur_anchor = next_off()
      cur_head = head_offset
    end
  else
    if anchor_offset < head_offset then
      cur_anchor = prev_off()
      cur_head = head_offset
    else
      cur_anchor = head_offset
      cur_head = next_off()
    end
  end

  for _ = 1, count do
    if is_prev then
      local a, h = word_step_backward(buf_text, cur_anchor, cur_head, target, long)
      if a == cur_anchor and h == cur_head then break end
      cur_anchor = a
      cur_head = h
    else
      local a, h = word_step_forward(buf_text, cur_anchor, cur_head, target, long)
      if a == cur_anchor and h == cur_head then break end
      cur_anchor = a
      cur_head = h
    end
  end

  local word = state_mod.range_new(
    state_mod.offset_to_pos(bufnr, cur_anchor),
    state_mod.offset_to_pos(bufnr, cur_head)
  )
  if extend then
    -- Helix's extend_word_impl extends the original range to the cursor of the
    -- computed word motion.
    return state_mod.range_put_cursor(bufnr, range, state_mod.range_cursor(bufnr, word), true)
  end
  return word
end

-- Horizontal character motion (h, l), walking grapheme boundaries across
-- line endings like Helix's movement::move_horizontally.
function M.move_char(bufnr, dir, count, extend)
  local s = state_mod.get_state(bufnr)
  local new_ranges = {}

  for _, r in ipairs(s.ranges) do
    local pos = state_mod.range_cursor(bufnr, r)

    for _ = 1, count do
      if dir == "left" then
        pos = state_mod.prev_grapheme_pos(bufnr, pos)
      else
        pos = state_mod.next_grapheme_pos(bufnr, pos)
      end
    end

    local new_r = state_mod.range_put_cursor(bufnr, r, pos, extend)
    -- Helix records the screen column, so a following vertical motion keeps the
    -- column a tab expands to rather than the byte offset.
    local visual = 0
    if not state_mod.pos_is_eof(bufnr, pos) then
      local lines = vim.api.nvim_buf_get_lines(bufnr, pos.row, pos.row + 1, false)
      visual = char_mod.visual_col(lines[1] or "", pos.col, indent_mod.tab_width())
    end
    new_r.old_visual_col = visual
    table.insert(new_ranges, new_r)
  end

  s.ranges, s.primary_index = state_mod.normalize_selection(bufnr, new_ranges, s.primary_index)
end

-- The last line Helix's vertical motions may reach. Helix documents always end
-- with a newline, which makes the trailing empty line addressable.
local function last_vertical_line(bufnr)
  local line_count = vim.api.nvim_buf_line_count(bufnr)
  if vim.bo[bufnr].endofline then
    return line_count
  end
  return line_count - 1
end

-- Vertical motion (j, k), matching Helix's movement::move_vertically: the
-- cursor may land one past the end of a line (on its line ending) and may
-- reach the empty line after the final newline.
function M.move_line(bufnr, dir, count, extend)
  local s = state_mod.get_state(bufnr)
  local line_count = vim.api.nvim_buf_line_count(bufnr)
  local max_line = last_vertical_line(bufnr)
  local new_ranges = {}

  local tab_width = indent_mod.tab_width()
  for _, r in ipairs(s.ranges) do
    local cur = state_mod.range_cursor(bufnr, r)
    local desired_col = r.old_visual_col
    if desired_col == nil then
      local cur_lines = vim.api.nvim_buf_get_lines(bufnr, cur.row, cur.row + 1, false)
      desired_col = char_mod.visual_col(cur_lines[1] or "", cur.col, tab_width)
    end

    local target_line = cur.row
    if dir == "down" then
      target_line = math.min(max_line, cur.row + count)
    elseif dir == "up" then
      target_line = math.max(0, cur.row - count)
    end

    local on_phantom_line = target_line >= line_count

    -- Helix keeps the selection untouched when extending onto an empty last line.
    if extend and on_phantom_line then
      table.insert(new_ranges, r)
    else
      local target_pos
      if on_phantom_line then
        target_pos = state_mod.pos_eof(bufnr)
      else
        local lines = vim.api.nvim_buf_get_lines(bufnr, target_line, target_line + 1, false)
        local line = lines[1] or ""
        target_pos = state_mod.pos_new(target_line, char_mod.col_at_visual(line, desired_col, tab_width))
      end

      local new_r = state_mod.range_put_cursor(bufnr, r, target_pos, extend)
      new_r.old_visual_col = desired_col
      table.insert(new_ranges, new_r)
    end
  end

  s.ranges, s.primary_index = state_mod.normalize_selection(bufnr, new_ranges, s.primary_index)
end

-- Word movements dispatch
function M.move_word(bufnr, target, count, extend, long)
  local s = state_mod.get_state(bufnr)
  local new_ranges = {}
  for _, r in ipairs(s.ranges) do
    local new_r = M.move_range_word(bufnr, r, target, count, extend, long)
    table.insert(new_ranges, new_r)
  end
  s.ranges, s.primary_index = state_mod.normalize_selection(bufnr, new_ranges, s.primary_index)
end

-- Find / till character across buffer (f, t, F, T)
function M.find_char(bufnr, dir, inclusive, extend, ch, count)
  count = count or 1
  local s = state_mod.get_state(bufnr)
  local buf_text = M.get_buffer_text(bufnr)
  local new_ranges = {}

  -- Every occurrence of the char, as 0-based offsets.
  local occurrences = {}
  do
    local p = 1
    while true do
      local idx = string.find(buf_text, ch, p, true)
      if not idx then break end
      occurrences[#occurrences + 1] = idx - 1
      p = idx + 1
    end
  end

  for _, r in ipairs(s.ranges) do
    local cursor_pos = state_mod.range_cursor(bufnr, r)
    local cur_offset = state_mod.pos_to_offset(bufnr, cursor_pos)
    local head_offset = state_mod.pos_to_offset(bufnr, state_mod.next_grapheme_pos(bufnr, cursor_pos))

    -- Helix starts exclusive searches one grapheme further out so that
    -- repeating the motion keeps advancing.
    local search_start
    if dir == "forward" then
      search_start = inclusive and head_offset or (head_offset + 1)
    else
      -- Helix searches strictly before the cursor: an inclusive backward
      -- search skips the grapheme under the cursor, an exclusive one skips
      -- the grapheme before it as well.
      search_start = inclusive and cur_offset
        or state_mod.pos_to_offset(bufnr, state_mod.prev_grapheme_pos(bufnr, cursor_pos))
    end

    local found_offset = nil
    local matches = 0
    if dir == "forward" then
      for _, off in ipairs(occurrences) do
        if off >= search_start then
          matches = matches + 1
          if matches == count then
            found_offset = off
            break
          end
        end
      end
    else
      for i = #occurrences, 1, -1 do
        local off = occurrences[i]
        if off < search_start then
          matches = matches + 1
          if matches == count then
            found_offset = off
            break
          end
        end
      end
    end

    if found_offset then
      -- Helix targets the found grapheme itself and lets put_cursor expand it.
      local target_offset = found_offset
      if not inclusive then
        target_offset = (dir == "forward") and (found_offset - 1) or (found_offset + 1)
      end
      local target_pos = state_mod.offset_to_pos(bufnr, math.max(0, target_offset))
      -- A non-extending motion collapses to the cursor first, so the new
      -- selection spans from the cursor to the match.
      local base = extend and r or state_mod.range_point(bufnr, cursor_pos)
      table.insert(new_ranges, state_mod.range_put_cursor(bufnr, base, target_pos, true))
    else
      table.insert(new_ranges, r)
    end
  end

  s.ranges, s.primary_index = state_mod.normalize_selection(bufnr, new_ranges, s.primary_index)
  s.last_motion = { type = "find_char", dir = dir, inclusive = inclusive, ch = ch }
end

-- Line bound motions (gh, gl, gs)
function M.goto_line_start(bufnr, extend)
  local s = state_mod.get_state(bufnr)
  local new_ranges = {}
  for _, r in ipairs(s.ranges) do
    local cur = state_mod.range_cursor(bufnr, r)
    local target = state_mod.pos_new(cur.row, 0)
    table.insert(new_ranges, state_mod.range_put_cursor(bufnr, r, target, extend))
  end
  s.ranges, s.primary_index = state_mod.normalize_selection(bufnr, new_ranges, s.primary_index)
end

function M.goto_line_end(bufnr, extend)
  local s = state_mod.get_state(bufnr)
  local new_ranges = {}
  for _, r in ipairs(s.ranges) do
    local cur = state_mod.range_cursor(bufnr, r)
    local lines = vim.api.nvim_buf_get_lines(bufnr, cur.row, cur.row + 1, false)
    local line = lines[1] or ""
    local col = math.max(0, #line - 1)
    if #line > 0 then
      local _, _, prev_idx = char_mod.prev_char_at(line, #line)
      col = prev_idx or col
    end
    local target = state_mod.pos_new(cur.row, col)
    table.insert(new_ranges, state_mod.range_put_cursor(bufnr, r, target, extend))
  end
  s.ranges, s.primary_index = state_mod.normalize_selection(bufnr, new_ranges, s.primary_index)
end

function M.goto_first_nonwhitespace(bufnr, extend)
  local s = state_mod.get_state(bufnr)
  local new_ranges = {}
  for _, r in ipairs(s.ranges) do
    local cur = state_mod.range_cursor(bufnr, r)
    local lines = vim.api.nvim_buf_get_lines(bufnr, cur.row, cur.row + 1, false)
    local line = lines[1] or ""
    local first_non_ws = line:find("%S")
    local col = first_non_ws and (first_non_ws - 1) or 0
    local target = state_mod.pos_new(cur.row, col)
    table.insert(new_ranges, state_mod.range_put_cursor(bufnr, r, target, extend))
  end
  s.ranges, s.primary_index = state_mod.normalize_selection(bufnr, new_ranges, s.primary_index)
end

-- File bound motions (gg, ge)
function M.goto_file_start(bufnr, extend)
  local s = state_mod.get_state(bufnr)
  local target = state_mod.pos_new(0, 0)
  local new_ranges = {}
  for _, r in ipairs(s.ranges) do
    table.insert(new_ranges, state_mod.range_put_cursor(bufnr, r, target, extend))
  end
  s.ranges, s.primary_index = state_mod.normalize_selection(bufnr, new_ranges, s.primary_index)
end

function M.goto_file_end(bufnr, extend)
  local s = state_mod.get_state(bufnr)
  local line_count = vim.api.nvim_buf_line_count(bufnr)
  local last_row = math.max(0, line_count - 1)
  -- Helix's goto_last_line skips a blank final line and lands on the start of
  -- the last line with content.
  local target = state_mod.pos_new(last_row, 0)
  local new_ranges = {}
  for _, r in ipairs(s.ranges) do
    table.insert(new_ranges, state_mod.range_put_cursor(bufnr, r, target, extend))
  end
  s.ranges, s.primary_index = state_mod.normalize_selection(bufnr, new_ranges, s.primary_index)
end

-- Goto line number (G)
function M.goto_line(bufnr, line_num, extend)
  local s = state_mod.get_state(bufnr)
  local line_count = vim.api.nvim_buf_line_count(bufnr)
  local target_row = math.max(0, math.min(line_num - 1, line_count - 1))
  local target = state_mod.pos_new(target_row, 0)
  local new_ranges = {}
  for _, r in ipairs(s.ranges) do
    table.insert(new_ranges, state_mod.range_put_cursor(bufnr, r, target, extend))
  end
  s.ranges, s.primary_index = state_mod.normalize_selection(bufnr, new_ranges, s.primary_index)
end

-- Goto column number (g|)
function M.goto_column(bufnr, col_num, extend)
  local s = state_mod.get_state(bufnr)
  local new_ranges = {}
  for _, r in ipairs(s.ranges) do
    local cur = state_mod.range_cursor(bufnr, r)
    local lines = vim.api.nvim_buf_get_lines(bufnr, cur.row, cur.row + 1, false)
    local line = lines[1] or ""
    local col = math.max(0, math.min(col_num - 1, #line))
    local target = state_mod.pos_new(cur.row, col)
    table.insert(new_ranges, state_mod.range_put_cursor(bufnr, r, target, extend))
  end
  s.ranges, s.primary_index = state_mod.normalize_selection(bufnr, new_ranges, s.primary_index)
end

-- Paragraph movement (]p, [p)
function M.goto_paragraph(bufnr, dir, count, extend)
  local s = state_mod.get_state(bufnr)
  local line_count = vim.api.nvim_buf_line_count(bufnr)
  local lines = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)
  local new_ranges = {}

  for _, r in ipairs(s.ranges) do
    local cur = state_mod.range_cursor(bufnr, r)
    local row = cur.row
    for _ = 1, count do
      if dir == "next" then
        local found_blank = false
        while row < line_count - 1 do
          row = row + 1
          if #lines[row + 1] == 0 then
            found_blank = true
          elseif found_blank and #lines[row + 1] > 0 then
            break
          end
        end
      else
        local found_blank = false
        while row > 0 do
          row = row - 1
          if #lines[row + 1] == 0 then
            found_blank = true
          elseif found_blank and #lines[row + 1] > 0 then
            break
          end
        end
      end
    end
    local target = state_mod.pos_new(row, 0)
    table.insert(new_ranges, state_mod.range_put_cursor(bufnr, r, target, extend))
  end

  s.ranges, s.primary_index = state_mod.normalize_selection(bufnr, new_ranges, s.primary_index)
end

-- Line selection (x, X, Alt-x)
-- Faithful port of Helix commands::extend_line_impl.
local function extend_line(bufnr, count, above)
  count = count or 1
  local s = state_mod.get_state(bufnr)
  local len_lines = state_mod.len_lines(bufnr)
  local new_ranges = {}

  for _, r in ipairs(s.ranges) do
    local start_line, end_line = state_mod.range_line_range(bufnr, r)
    local start = state_mod.line_start(bufnr, start_line)
    local finish = state_mod.line_start(bufnr, math.min(end_line + 1, len_lines))

    local anchor, head
    local whole_lines = state_mod.pos_eq(state_mod.range_from(r), start)
      and state_mod.pos_eq(state_mod.range_to(r), finish)

    if whole_lines then
      if above then
        anchor = finish
        head = state_mod.line_start(bufnr, math.max(0, start_line - count))
      else
        anchor = start
        head = state_mod.line_start(bufnr, math.min(end_line + count + 1, len_lines))
      end
    else
      if above then
        anchor = finish
        head = state_mod.line_start(bufnr, math.max(0, start_line - (count - 1)))
      else
        anchor = start
        head = state_mod.line_start(bufnr, math.min(end_line + count, len_lines))
      end
    end

    table.insert(new_ranges, state_mod.range_new(anchor, head))
  end

  s.ranges, s.primary_index = state_mod.normalize_selection(bufnr, new_ranges, s.primary_index)
end

function M.extend_line_below(bufnr, count)
  extend_line(bufnr, count, false)
end

function M.extend_line_above(bufnr, count)
  extend_line(bufnr, count, true)
end

-- X: Extend to line bounds
function M.extend_to_line_bounds(bufnr)
  local s = state_mod.get_state(bufnr)
  local len_lines = state_mod.len_lines(bufnr)
  local new_ranges = {}

  for _, r in ipairs(s.ranges) do
    local start_line, end_line = state_mod.range_line_range(bufnr, r)
    local start = state_mod.line_start(bufnr, start_line)
    local finish = state_mod.line_start(bufnr, math.min(end_line + 1, len_lines))
    local new_r = state_mod.range_with_direction(state_mod.range_new(start, finish), state_mod.range_direction(r))
    table.insert(new_ranges, new_r)
  end

  s.ranges, s.primary_index = state_mod.normalize_selection(bufnr, new_ranges, s.primary_index)
end

-- Alt-x: Shrink to line bounds
function M.shrink_to_line_bounds(bufnr)
  local s = state_mod.get_state(bufnr)
  local line_count = vim.api.nvim_buf_line_count(bufnr)
  local new_ranges = {}

  for _, r in ipairs(s.ranges) do
    local start_line, end_line = state_mod.range_line_range(bufnr, r)

    -- Helix leaves single-line selections untouched.
    if start_line == end_line then
      table.insert(new_ranges, r)
      goto continue
    end

    local start_pos = state_mod.pos_new(start_line, 0)
    local end_pos = nil
    if end_line + 1 < line_count then
      end_pos = state_mod.pos_new(end_line + 1, 0)
    else
      local last_line = vim.api.nvim_buf_get_lines(bufnr, line_count - 1, line_count, false)[1] or ""
      end_pos = state_mod.pos_new(line_count - 1, #last_line)
    end

    local from_pos = state_mod.range_from(r)
    local to_pos = state_mod.range_to(r)

    if not state_mod.pos_eq(start_pos, from_pos) then
      local s_row = math.min(line_count - 1, start_line + 1)
      start_pos = state_mod.pos_new(s_row, 0)
    end

    if not state_mod.pos_eq(end_pos, to_pos) then
      end_pos = state_mod.pos_new(end_line, 0)
    end

    if state_mod.pos_cmp(start_pos, end_pos) < 0 then
      table.insert(new_ranges, state_mod.range_with_direction(state_mod.range_new(start_pos, end_pos), state_mod.range_direction(r)))
    else
      table.insert(new_ranges, r)
    end
    ::continue::
  end

  s.ranges, s.primary_index = state_mod.normalize_selection(bufnr, new_ranges, s.primary_index)
end

-- Select all (%) -- Helix selects the whole document, including its final newline.
function M.select_all(bufnr)
  local s = state_mod.get_state(bufnr)
  local line_count = vim.api.nvim_buf_line_count(bufnr)
  local last_row = math.max(0, line_count - 1)
  local last_line = vim.api.nvim_buf_get_lines(bufnr, last_row, last_row + 1, false)[1] or ""
  local anchor = state_mod.pos_new(0, 0)
  local head = nil
  if vim.bo[bufnr].endofline then
    head = state_mod.pos_eof(bufnr)
  else
    head = state_mod.pos_new(last_row, #last_line)
  end
  s.ranges = { state_mod.range_new(anchor, head) }
  s.primary_index = 1
end

return M
