local char_mod = require("helix.char")
local indent_mod = require("helix.indent")

local M = {}

-- Buffer local state storage: bufnr -> state table
local buffer_states = {}

-- Position utilities: { row = 0-indexed, col = 0-indexed byte offset }
function M.pos_new(row, col)
  return { row = math.max(0, row), col = math.max(0, col) }
end

function M.pos_clone(pos)
  return { row = pos.row, col = pos.col }
end

function M.pos_cmp(a, b)
  if a.row < b.row then return -1 end
  if a.row > b.row then return 1 end
  if a.col < b.col then return -1 end
  if a.col > b.col then return 1 end
  return 0
end

function M.pos_eq(a, b)
  return a.row == b.row and a.col == b.col
end

function M.pos_min(a, b)
  return M.pos_cmp(a, b) <= 0 and a or b
end

function M.pos_max(a, b)
  return M.pos_cmp(a, b) >= 0 and a or b
end

-- Helix documents keep their final newline, which makes the empty line after
-- it addressable. That line is modelled as row == line_count, col == 0 here;
-- call M.pos_for_buf before touching the buffer with such a position.
function M.pos_eof(bufnr)
  local n = vim.api.nvim_buf_line_count(bufnr)
  if n == 0 or vim.bo[bufnr].endofline then
    return M.pos_new(n, 0)
  end
  -- Without a final line ending the document ends inside its last line.
  local last = vim.api.nvim_buf_get_lines(bufnr, n - 1, n, false)[1] or ""
  return M.pos_new(n - 1, #last)
end

function M.pos_is_eof(bufnr, pos)
  return pos.row >= vim.api.nvim_buf_line_count(bufnr)
end

-- Helix's Text::len_lines counts the empty line after the final newline.
function M.len_lines(bufnr)
  local n = vim.api.nvim_buf_line_count(bufnr)
  if vim.bo[bufnr].endofline and n > 0 then
    return n + 1
  end
  return n
end

-- Helix's Text::line_to_char expressed as one of our positions.
function M.line_start(bufnr, row)
  if row >= vim.api.nvim_buf_line_count(bufnr) then
    return M.pos_eof(bufnr)
  end
  return M.pos_new(math.max(row, 0), 0)
end

-- Give a position a real line to work with: Helix's empty final line does
-- not exist in a Neovim buffer, so append one when needed.
function M.ensure_pos_line(bufnr, pos)
  if not M.pos_is_eof(bufnr, pos) then
    return pos
  end
  if not vim.bo[bufnr].endofline then
    -- Without a final newline the document has no virtual line.
    return M.pos_for_buf(bufnr, pos)
  end
  local row = vim.api.nvim_buf_line_count(bufnr)
  vim.api.nvim_buf_set_lines(bufnr, -1, -1, false, { "" })
  -- The new line sits after the final newline, so the document no longer ends
  -- with one (writing the file adds it back, as Helix does).
  vim.bo[bufnr].endofline = false
  return M.pos_new(row, 0)
end

-- Convert a position into one that can be used with buffer functions.
function M.pos_for_buf(bufnr, pos)
  local line_count = vim.api.nvim_buf_line_count(bufnr)
  if line_count == 0 then
    return M.pos_new(0, 0)
  end
  if pos.row >= line_count then
    -- The empty final line begins past the end of the last line.
    local last = vim.api.nvim_buf_get_lines(bufnr, line_count - 1, line_count, false)[1] or ""
    return M.pos_new(line_count - 1, #last)
  end
  local r = math.max(0, math.min(pos.row, line_count - 1))
  local lines = vim.api.nvim_buf_get_lines(bufnr, r, r + 1, false)
  local line = lines[1] or ""
  local c = math.max(0, math.min(pos.col, #line))
  return M.pos_new(r, c)
end

-- Clamp position to valid buffer bounds
function M.pos_clamp(bufnr, pos)
  local line_count = vim.api.nvim_buf_line_count(bufnr)
  if line_count == 0 then
    return M.pos_new(0, 0)
  end
  if pos.row >= line_count and vim.bo[bufnr].endofline then
    return M.pos_new(line_count, 0)
  end
  return M.pos_for_buf(bufnr, pos)
end

-- Get length in bytes of next grapheme at pos
function M.next_grapheme_pos(bufnr, pos)
  local line_count = vim.api.nvim_buf_line_count(bufnr)
  if line_count == 0 then return M.pos_new(0, 0) end
  if pos.row >= line_count then
    return M.pos_new(line_count, 0)
  end
  local r = math.max(0, math.min(pos.row, line_count - 1))
  local lines = vim.api.nvim_buf_get_lines(bufnr, r, r + 1, false)
  local line = lines[1] or ""
  if pos.col < #line then
    local _, len = char_mod.char_at(line, pos.col)
    return M.pos_new(r, pos.col + len)
  else
    -- At end of line, advance to next line
    if r < line_count - 1 then
      return M.pos_new(r + 1, 0)
    elseif vim.bo[bufnr].endofline then
      -- The line ending of the last line leads to the empty final line.
      return M.pos_new(line_count, 0)
    else
      return M.pos_new(r, #line)
    end
  end
end

-- Get previous grapheme pos
function M.prev_grapheme_pos(bufnr, pos)
  local line_count = vim.api.nvim_buf_line_count(bufnr)
  if line_count == 0 then return M.pos_new(0, 0) end
  if pos.row >= line_count then
    local r = line_count - 1
    local lines = vim.api.nvim_buf_get_lines(bufnr, r, r + 1, false)
    return M.pos_new(r, #(lines[1] or ""))
  end
  if pos.col > 0 then
    local lines = vim.api.nvim_buf_get_lines(bufnr, pos.row, pos.row + 1, false)
    local line = lines[1] or ""
    local _, _, prev_idx = char_mod.prev_char_at(line, pos.col)
    if prev_idx then
      return M.pos_new(pos.row, prev_idx)
    else
      return M.pos_new(pos.row, 0)
    end
  else
    if pos.row > 0 then
      local prev_r = pos.row - 1
      local lines = vim.api.nvim_buf_get_lines(bufnr, prev_r, prev_r + 1, false)
      local line = lines[1] or ""
      return M.pos_new(prev_r, #line)
    else
      return M.pos_new(0, 0)
    end
  end
end

-- Range constructor: anchor and head are positions
function M.range_new(anchor, head, old_visual_col)
  return {
    anchor = M.pos_clone(anchor),
    head = M.pos_clone(head),
    old_visual_col = old_visual_col,
  }
end

-- Point range: a zero-width range at pos grown by one grapheme, like Helix's
-- Range::point + Range::min_width_1. At the end of a line this selects the
-- line ending, and at the end of the buffer it stays zero-width.
function M.range_point(bufnr, pos)
  local clamped = M.pos_clamp(bufnr, pos)
  return M.range_new(clamped, M.next_grapheme_pos(bufnr, clamped))
end

function M.range_clone(r)
  return M.range_new(r.anchor, r.head, r.old_visual_col)
end

function M.range_from(r)
  return M.pos_cmp(r.anchor, r.head) <= 0 and r.anchor or r.head
end

function M.range_to(r)
  return M.pos_cmp(r.anchor, r.head) >= 0 and r.anchor or r.head
end

function M.range_direction(r)
  return M.pos_cmp(r.head, r.anchor) >= 0 and "forward" or "backward"
end

function M.range_flip(r)
  return M.range_new(r.head, r.anchor, r.old_visual_col)
end

function M.range_with_direction(r, dir)
  if M.range_direction(r) == dir then
    return r
  else
    return M.range_flip(r)
  end
end

-- Checks if range covers only 1 character
function M.range_is_single_char(bufnr, r)
  local from_pos = M.range_from(r)
  local to_pos = M.range_to(r)
  return M.pos_eq(M.next_grapheme_pos(bufnr, from_pos), to_pos)
end

-- Range line range according to Helix Range::line_range
function M.range_line_range(bufnr, r)
  local from_pos = M.range_from(r)
  local to_pos = M.range_to(r)
  local end_pos = to_pos
  if M.pos_cmp(from_pos, to_pos) < 0 then
    end_pos = M.prev_grapheme_pos(bufnr, to_pos)
    if M.pos_cmp(end_pos, from_pos) < 0 then
      end_pos = from_pos
    end
  end
  return from_pos.row, end_pos.row
end

-- Cursor position for Range according to Helix block cursor semantics:
-- If head > anchor (forward), cursor is grapheme before head.
-- If head <= anchor (backward), cursor is head.
function M.range_cursor(bufnr, r)
  if M.pos_cmp(r.head, r.anchor) > 0 then
    local lines = vim.api.nvim_buf_get_lines(bufnr, math.min(r.head.row, vim.api.nvim_buf_line_count(bufnr) - 1), math.min(r.head.row, vim.api.nvim_buf_line_count(bufnr) - 1) + 1, false)
    local line = lines[1] or ""
    if r.head.col == 0 and r.head.row > 0 then
      local prev_r = r.head.row - 1
      local prev_line = vim.api.nvim_buf_get_lines(bufnr, prev_r, prev_r + 1, false)[1] or ""
      return M.pos_new(prev_r, #prev_line)
    end
    local _, _, prev_idx = char_mod.prev_char_at(line, r.head.col)
    return M.pos_new(r.head.row, prev_idx or 0)
  else
    return M.pos_clone(r.head)
  end
end

-- Put cursor method matching Helix Range::put_cursor
function M.range_put_cursor(bufnr, range, target_pos, extend)
  target_pos = M.pos_clamp(bufnr, target_pos)
  if not extend then
    return M.range_point(bufnr, target_pos)
  end

  local anchor = range.anchor
  local head = range.head
  local target_next = M.next_grapheme_pos(bufnr, target_pos)

  if M.pos_cmp(head, anchor) >= 0 and M.pos_cmp(target_pos, anchor) < 0 then
    -- crossing backward
    anchor = M.next_grapheme_pos(bufnr, anchor)
  elseif M.pos_cmp(head, anchor) < 0 and M.pos_cmp(target_pos, anchor) >= 0 then
    -- crossing forward
    anchor = M.prev_grapheme_pos(bufnr, anchor)
  end

  -- Like Helix's Range::new this drops old_visual_position; motions that track
  -- the screen column (vertical motion) set it again afterwards.
  if M.pos_cmp(anchor, target_pos) <= 0 then
    return M.range_new(anchor, target_next)
  else
    return M.range_new(anchor, target_pos)
  end
end

-- Grow a zero-width range by one grapheme, matching Helix's Range::min_width_1.
-- At the end of the buffer the range stays zero-width, as in Helix.
function M.range_min_width(bufnr, r)
  if not M.pos_eq(r.anchor, r.head) then
    return r
  end
  local next_pos = M.next_grapheme_pos(bufnr, r.head)
  return M.range_new(r.anchor, next_pos, r.old_visual_col)
end

-- Range covers whole lines, matching Helix's commands::selection_is_linewise
function M.range_is_linewise(bufnr, r)
  local from_pos = M.range_from(r)
  local to_pos = M.range_to(r)

  -- Helix checks slice.len_lines() < 2, i.e. the slice must contain a newline.
  if from_pos.row >= to_pos.row then
    return false
  end
  if from_pos.col ~= 0 then
    return false
  end

  local start_line, end_line = M.range_line_range(bufnr, r)
  local line_count = vim.api.nvim_buf_line_count(bufnr)

  -- Helix compares against line_to_char(min(end_line + 1, len_lines)), which is
  -- the start of the line after the last selected one, or the document's end
  -- when the last selected line is the final one.
  local end_pos
  if end_line + 1 < line_count then
    end_pos = M.pos_new(end_line + 1, 0)
  else
    end_pos = M.pos_eof(bufnr)
  end

  return M.pos_eq(from_pos, M.pos_new(start_line, 0)) and M.pos_eq(to_pos, end_pos)
end

-- Check if two ranges overlap
function M.range_overlaps(a, b)
  local a_from = M.range_from(a)
  local a_to = M.range_to(a)
  local b_from = M.range_from(b)
  local b_to = M.range_to(b)
  if M.pos_eq(a_from, b_from) then return true end
  return (M.pos_cmp(a_to, b_from) > 0 and M.pos_cmp(b_to, a_from) > 0)
end

-- Merge two overlapping ranges
function M.range_merge(a, b)
  local from_pos = M.pos_min(M.range_from(a), M.range_from(b))
  local to_pos = M.pos_max(M.range_to(a), M.range_to(b))
  if M.range_direction(a) == "backward" and M.range_direction(b) == "backward" then
    return M.range_new(to_pos, from_pos)
  else
    return M.range_new(from_pos, to_pos)
  end
end

-- Normalize selection: sort, merge overlaps, adjust primary_index
function M.normalize_selection(bufnr, ranges, primary_index)
  if #ranges == 0 then
    local p = M.pos_new(0, 0)
    return { M.range_point(bufnr, p) }, 1
  end

  local primary = ranges[primary_index or 1] or ranges[1]

  -- Sort by range_from
  table.sort(ranges, function(r1, r2)
    return M.pos_cmp(M.range_from(r1), M.range_from(r2)) < 0
  end)

  local merged = {}
  for _, r in ipairs(ranges) do
    if #merged == 0 then
      table.insert(merged, r)
    else
      local last = merged[#merged]
      if M.range_overlaps(last, r) then
        local new_r = M.range_merge(last, r)
        if primary == last or primary == r then
          primary = new_r
        end
        merged[#merged] = new_r
      else
        table.insert(merged, r)
      end
    end
  end

  local new_primary_idx = 1
  for i, r in ipairs(merged) do
    if r == primary or (M.pos_eq(r.anchor, primary.anchor) and M.pos_eq(r.head, primary.head)) then
      new_primary_idx = i
      break
    end
  end

  return merged, new_primary_idx
end

-- Convert (row, col) to continuous 0-based buffer byte offset
function M.pos_to_offset(bufnr, pos)
  local line_count = vim.api.nvim_buf_line_count(bufnr)
  if line_count == 0 then return 0 end
  if pos.row >= line_count then
    -- Helix's empty final line sits one past the last line ending.
    local lines = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)
    local offset = 0
    for _, l in ipairs(lines) do
      offset = offset + #l + 1
    end
    if not vim.bo[bufnr].endofline then
      offset = offset - 1
    end
    return offset
  end
  local target_row = math.min(pos.row, line_count - 1)
  if target_row < 0 then return 0 end
  local lines = vim.api.nvim_buf_get_lines(bufnr, 0, target_row, false)
  local offset = 0
  for _, l in ipairs(lines) do
    offset = offset + #l + 1 -- +1 for newline
  end
  return offset + pos.col
end

-- Convert continuous 0-based buffer byte offset to (row, col)
function M.offset_to_pos(bufnr, offset)
  local lines = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)
  local cur = 0
  for r, l in ipairs(lines) do
    local next_cur = cur + #l + 1
    if offset < next_cur then
      local c = math.min(math.max(0, offset - cur), #l)
      return M.pos_new(r - 1, c)
    end
    if r == #lines then
      if offset >= next_cur and vim.bo[bufnr].endofline then
        return M.pos_new(#lines, 0)
      end
      local c = math.min(math.max(0, offset - cur), #l)
      return M.pos_new(r - 1, c)
    end
    cur = next_cur
  end
  return M.pos_new(#lines - 1, #(lines[#lines] or ""))
end

-- Collapse a document whose last buffer line is empty into the canonical
-- representation (no trailing empty line, document ends with a newline) so
-- that saving writes Helix's text instead of an extra blank line.
function M.normalize_eol(bufnr)
  -- A kept final newline already represents a trailing empty line correctly.
  if vim.bo[bufnr].endofline then return end
  local n = vim.api.nvim_buf_line_count(bufnr)
  if n == 1 then
    -- An empty Helix document has no lines at all, so the file is empty.
    -- Neovim always terminates its single (empty) buffer line, but writing in
    -- binary mode omits the line ending.
    local only = vim.api.nvim_buf_get_lines(bufnr, 0, 1, false)[1]
    if only == "" then
      vim.bo[bufnr].binary = true
      vim.api.nvim_create_autocmd("BufWritePost", {
        buffer = bufnr,
        once = true,
        callback = function(args) vim.bo[args.buf].binary = false end,
      })
    end
    return
  end
  local last = vim.api.nvim_buf_get_lines(bufnr, n - 1, n, false)[1]
  if last ~= "" then return end
  vim.api.nvim_buf_set_lines(bufnr, n - 1, n, false, {})
  vim.bo[bufnr].endofline = true
end

-- The buffer contents as Helix's text, which ends with a newline.
function M.get_text(bufnr)
  local lines = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)
  local text = table.concat(lines, "\n")
  if vim.bo[bufnr].endofline and #lines > 0 then
    text = text .. "\n"
  end
  return text
end

-- Make the buffer hold exactly `text`, including its final newline state.
function M.set_text(bufnr, text)
  local lines
  if text == "" then
    lines = {}
    -- An empty document has no line ending to keep.
    vim.bo[bufnr].endofline = false
  else
    lines = vim.split(text, "\n", { plain = true })
    if lines[#lines] == "" then
      table.remove(lines)
      vim.bo[bufnr].endofline = true
    else
      vim.bo[bufnr].endofline = false
    end
    if #lines == 0 then
      lines = { "" }
    end
  end
  vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, lines)
end

-- Replace the text between two positions with the given buffer lines. The
-- positions may include Helix's virtual final line, whose newline cannot be
-- expressed as a buffer position, so that case rewrites the buffer tail.
function M.replace_range(bufnr, from_pos, to_pos, replacement)
  local line_count = vim.api.nvim_buf_line_count(bufnr)
  if to_pos.row >= line_count and line_count > 0 then
    local prefix = M.get_text_range(bufnr, M.pos_new(0, 0), from_pos)
    local result = prefix .. table.concat(replacement, "\n")
    local lines
    if result == "" then
      lines = {}
    else
      lines = vim.split(result, "\n", { plain = true })
      -- The buffer never keeps an empty line for a trailing newline.
      if #lines > 1 and lines[#lines] == "" then
        table.remove(lines)
      end
    end
    vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, lines)
    -- The document's final newline is part of its text, so it follows the
    -- replacement: replacing it away leaves a document that does not end with
    -- one, even though writing still terminates the file (like Helix).
    vim.bo[bufnr].endofline = result:sub(-1) == "\n"
  else
    local a = M.pos_for_buf(bufnr, from_pos)
    local b = M.pos_for_buf(bufnr, to_pos)
    vim.api.nvim_buf_set_text(bufnr, a.row, a.col, b.row, b.col, replacement)
  end
end

-- Get text slice between two positions [from_pos, to_pos)
function M.get_text_range(bufnr, from_pos, to_pos)
  if M.pos_cmp(from_pos, to_pos) > 0 then
    from_pos, to_pos = to_pos, from_pos
  end
  -- A range that ends on Helix's virtual final line includes the newline that
  -- terminates the last real line.
  if M.pos_is_eof(bufnr, to_pos) and not M.pos_is_eof(bufnr, from_pos) then
    return M.get_text_range(bufnr, from_pos, M.pos_for_buf(bufnr, to_pos)) .. "\n"
  end
  from_pos = M.pos_for_buf(bufnr, from_pos)
  to_pos = M.pos_for_buf(bufnr, to_pos)
  if from_pos.row == to_pos.row then
    local lines = vim.api.nvim_buf_get_lines(bufnr, from_pos.row, from_pos.row + 1, false)
    local line = lines[1] or ""
    return string.sub(line, from_pos.col + 1, to_pos.col)
  end

  local lines = vim.api.nvim_buf_get_lines(bufnr, from_pos.row, to_pos.row + 1, false)
  if #lines == 0 then return "" end

  lines[1] = string.sub(lines[1] or "", from_pos.col + 1)
  lines[#lines] = string.sub(lines[#lines] or "", 1, to_pos.col)
  return table.concat(lines, "\n")
end

-- Get entire buffer state
function M.get_state(bufnr)
  bufnr = bufnr or vim.api.nvim_get_current_buf()
  if not buffer_states[bufnr] then
    -- Helix detects the indent style once, when the document is opened.
    indent_mod.get_style(bufnr)
    local win = vim.api.nvim_get_current_win()
    local win_cursor = vim.api.nvim_win_get_cursor(win)
    local initial_pos = M.pos_new(win_cursor[1] - 1, win_cursor[2])
    local range = M.range_point(bufnr, initial_pos)
    buffer_states[bufnr] = {
      bufnr = bufnr,
      mode = "normal", -- "normal", "select", "insert"
      ranges = { range },
      primary_index = 1,
      register = '"',
      registers = {},
      history = {},
      redo_stack = {},
      last_motion = nil,
      submode = nil,
    }
  end
  return buffer_states[bufnr]
end

function M.set_state(bufnr, s)
  buffer_states[bufnr] = s
end

function M.clear_state(bufnr)
  buffer_states[bufnr] = nil
  indent_mod.clear(bufnr)
end

return M
