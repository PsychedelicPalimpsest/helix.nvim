local state_mod = require("helix.state")
local movement_mod = require("helix.movement")
local char_mod = require("helix.char")

local M = {}

M.PAIRS = {
  ["("] = { "(", ")" }, [")"] = { "(", ")" }, ["b"] = { "(", ")" },
  ["{"] = { "{", "}" }, ["}"] = { "{", "}" }, ["B"] = { "{", "}" },
  ["["] = { "[", "]" }, ["]"] = { "[", "]" },
  ["<"] = { "<", ">" }, [">"] = { "<", ">" },
  ['"'] = { '"', '"' },
  ["'"] = { "'", "'" },
  ["`"] = { "`", "`" },
}

function M.get_pair(ch)
  return M.PAIRS[ch] or { ch, ch }
end

-- Find matching bracket from pos (mm)
function M.match_brackets(bufnr)
  local s = state_mod.get_state(bufnr)
  local buf_text = movement_mod.get_buffer_text(bufnr)
  local new_ranges = {}

  for _, r in ipairs(s.ranges) do
    local cur_offset = state_mod.pos_to_offset(bufnr, state_mod.range_cursor(bufnr, r))
    local ch = string.sub(buf_text, cur_offset + 1, cur_offset + 1)
    local pair = M.PAIRS[ch]
    local target_offset = nil

    if pair then
      local open_ch, close_ch = pair[1], pair[2]
      if ch == open_ch and open_ch ~= close_ch then
        -- Forward search for matching close_ch
        local depth = 1
        local p = cur_offset + 1
        while p < #buf_text do
          local c = string.sub(buf_text, p + 1, p + 1)
          if c == open_ch then depth = depth + 1
          elseif c == close_ch then
            depth = depth - 1
            if depth == 0 then
              target_offset = p
              break
            end
          end
          p = p + 1
        end
      elseif ch == close_ch and open_ch ~= close_ch then
        -- Backward search for matching open_ch
        local depth = 1
        local p = cur_offset - 1
        while p >= 0 do
          local c = string.sub(buf_text, p + 1, p + 1)
          if c == close_ch then depth = depth + 1
          elseif c == open_ch then
            depth = depth - 1
            if depth == 0 then
              target_offset = p
              break
            end
          end
          p = p - 1
        end
      end
    end

    if target_offset then
      local target_pos = state_mod.offset_to_pos(bufnr, target_offset)
      table.insert(new_ranges, state_mod.range_put_cursor(bufnr, r, target_pos, s.mode == "select"))
    else
      table.insert(new_ranges, r)
    end
  end

  s.ranges, s.primary_index = state_mod.normalize_selection(bufnr, new_ranges, s.primary_index)
end

-- Find surrounding pair around a range [from_off, to_off)
function M.find_surrounding_pair_for_range(buf_text, from_off, to_off, ch)
  local pair = M.get_pair(ch)
  local open_ch, close_ch = pair[1], pair[2]

  if open_ch == close_ch then
    -- Quotes search
    if from_off > 0 and to_off < #buf_text and
       string.sub(buf_text, from_off, from_off) == open_ch and
       string.sub(buf_text, to_off + 1, to_off + 1) == close_ch then
      return from_off - 1, to_off
    end
    if string.sub(buf_text, from_off + 1, from_off + 1) == open_ch and
       to_off > from_off and
       string.sub(buf_text, to_off, to_off) == close_ch then
      return from_off, to_off - 1
    end

    local left = nil
    for p = from_off, 0, -1 do
      local c = string.sub(buf_text, p + 1, p + 1)
      if char_mod.is_eol(c) then break end
      if c == open_ch then
        left = p
        break
      end
    end
    local right = nil
    for p = to_off, #buf_text - 1 do
      local c = string.sub(buf_text, p + 1, p + 1)
      if char_mod.is_eol(c) then break end
      if c == close_ch and p ~= left then
        right = p
        break
      end
    end
    if left and right and right > left then
      return left, right
    end
    return nil, nil
  end

  -- Balanced brackets
  -- 1. If selection boundaries ARE the brackets:
  if string.sub(buf_text, from_off + 1, from_off + 1) == open_ch and
     to_off > from_off and
     string.sub(buf_text, to_off, to_off) == close_ch then
    return from_off, to_off - 1
  end

  -- 2. If brackets are immediately outside selection:
  if from_off > 0 and to_off < #buf_text and
     string.sub(buf_text, from_off, from_off) == open_ch and
     string.sub(buf_text, to_off + 1, to_off + 1) == close_ch then
    return from_off - 1, to_off
  end

  -- 3. Nested outward search:
  local open_pos = nil
  local depth = 0
  for p = from_off, 0, -1 do
    local c = string.sub(buf_text, p + 1, p + 1)
    if c == close_ch and p < to_off - 1 then
      depth = depth + 1
    elseif c == open_ch then
      if depth == 0 then
        open_pos = p
        break
      else
        depth = depth - 1
      end
    end
  end

  if not open_pos then return nil, nil end

  local close_pos = nil
  depth = 0
  for p = to_off - 1, #buf_text - 1 do
    local c = string.sub(buf_text, p + 1, p + 1)
    if c == open_ch and p > open_pos then
      depth = depth + 1
    elseif c == close_ch then
      if depth == 0 then
        close_pos = p
        break
      else
        depth = depth - 1
      end
    end
  end

  return open_pos, close_pos
end

-- Find surrounding pair around cursor
function M.find_surrounding_pair(buf_text, cur_offset, ch)
  return M.find_surrounding_pair_for_range(buf_text, cur_offset, cur_offset + 1, ch)
end

-- Find closest enclosing surround pair
function M.find_closest_pair(buf_text, from_off, to_off)
  if not to_off then
    to_off = from_off + 1
  end
  local bracket_types = { "(", "{", "[", "<", '"', "'", "`" }
  local best_open, best_close = nil, nil
  local min_dist = math.huge

  for _, b in ipairs(bracket_types) do
    local o, c = M.find_surrounding_pair_for_range(buf_text, from_off, to_off, b)
    if o and c and c > o then
      local dist = c - o
      if dist < min_dist then
        min_dist = dist
        best_open, best_close = o, c
      end
    end
  end

  return best_open, best_close
end

-- Find the nth occurrence of `ch`, starting at `pos` itself when searching
-- forward (Helix's search::find_nth_char).
local function find_nth_char(text, ch, pos, direction, n)
  if not n or n < 1 then return nil end
  if direction == "forward" then
    local p = pos
    while p < #text do
      if string.sub(text, p + 1, p + 1) == ch then
        n = n - 1
        if n == 0 then return p end
      end
      p = p + 1
    end
  else
    local p = pos - 1
    while p >= 0 do
      if string.sub(text, p + 1, p + 1) == ch then
        n = n - 1
        if n == 0 then return p end
      end
      p = p - 1
    end
  end
  return nil
end

-- Helix's surround::find_nth_open_pair: walk left from the cursor, skipping
-- balanced pairs that are enclosed inside the search scope.
local function find_nth_open_pair(text, open_ch, close_ch, pos, n)
  if pos >= #text then return nil end
  if string.sub(text, pos + 1, pos + 1) == open_ch then return pos end
  local p = pos - 1
  local result = nil
  for _ = 1, n do
    local step_over = 0
    local found = false
    while p >= 0 do
      local c = string.sub(text, p + 1, p + 1)
      if c == close_ch then
        step_over = step_over + 1
        p = p - 1
      elseif c == open_ch and step_over == 0 then
        found = true
        break
      elseif c == open_ch then
        step_over = step_over - 1
        p = p - 1
      else
        p = p - 1
      end
    end
    if not found then return nil end
    result = p
    p = p - 1
  end
  return result
end

-- Helix's surround::find_nth_close_pair, the mirror image of the above.
local function find_nth_close_pair(text, open_ch, close_ch, pos, n)
  if pos >= #text then return nil end
  if string.sub(text, pos + 1, pos + 1) == close_ch then return pos end
  local p = pos + 1
  local result = nil
  for _ = 1, n do
    local step_over = 0
    local found = false
    while p < #text do
      local c = string.sub(text, p + 1, p + 1)
      if c == open_ch then
        step_over = step_over + 1
        p = p + 1
      elseif c == close_ch and step_over == 0 then
        found = true
        break
      elseif c == close_ch then
        step_over = step_over - 1
        p = p + 1
      else
        p = p + 1
      end
    end
    if not found then return nil end
    result = p
    p = p + 1
  end
  return result
end

-- Helix's surround::find_nth_pairs_pos for a buffer without syntax support.
-- Returns the pair as a selection (anchor, head) pair, preserving direction.
local function find_nth_pairs_pos(bufnr, text, ch, r, n)
  if #text < 2 then return nil end
  -- Helix refuses to look when the selection reaches past the text.
  if state_mod.pos_to_offset(bufnr, state_mod.range_to(r)) >= #text then return nil end

  local pair = M.get_pair(ch)
  local open_ch, close_ch = pair[1], pair[2]
  local pos = state_mod.pos_to_offset(bufnr, state_mod.range_cursor(bufnr, r))

  local open_pos, close_pos
  if open_ch == close_ch then
    -- On the pair character itself there is no way to tell which side to
    -- search, so Helix gives up instead of guessing.
    if string.sub(text, pos + 1, pos + 1) == open_ch then return nil end
    open_pos = find_nth_char(text, open_ch, pos, "backward", n)
    close_pos = find_nth_char(text, close_ch, pos, "forward", n)
  else
    open_pos = find_nth_open_pair(text, open_ch, close_ch, pos, n)
    close_pos = find_nth_close_pair(text, open_ch, close_ch, pos, n)
  end
  if not open_pos or not close_pos then return nil end
  if state_mod.range_direction(r) == "backward" then
    return close_pos, open_pos
  end
  return open_pos, close_pos
end

-- Paragraph textobject (mip, map)
function M.select_paragraph(bufnr, obj_type)
  local s = state_mod.get_state(bufnr)
  local line_count = vim.api.nvim_buf_line_count(bufnr)
  if line_count == 0 then return end
  local lines = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)
  local new_ranges = {}

  for _, r in ipairs(s.ranges) do
    local cur = state_mod.range_cursor(bufnr, r)
    local row = math.min(cur.row, line_count - 1)

    local is_blank = function(r_idx)
      local l = lines[r_idx + 1]
      return not l or l:match("^%s*$") ~= nil
    end

    -- If starting row is blank, search forward for non-blank line, then backward
    local target_row = row
    if is_blank(target_row) then
      local found = false
      for r_idx = row + 1, line_count - 1 do
        if not is_blank(r_idx) then
          target_row = r_idx
          found = true
          break
        end
      end
      if not found then
        for r_idx = row - 1, 0, -1 do
          if not is_blank(r_idx) then
            target_row = r_idx
            found = true
            break
          end
        end
      end
    end

    if is_blank(target_row) then
      table.insert(new_ranges, r)
    else
      -- Scan upward to start of paragraph
      local start_row = target_row
      while start_row > 0 and not is_blank(start_row - 1) do
        start_row = start_row - 1
      end

      -- Scan downward to end of paragraph
      local end_row = target_row
      while end_row < line_count - 1 and not is_blank(end_row + 1) do
        end_row = end_row + 1
      end

      local start_pos = state_mod.pos_new(start_row, 0)
      local end_pos = nil

      if obj_type == "inside" then
        if end_row + 1 < line_count then
          end_pos = state_mod.pos_new(end_row + 1, 0)
        else
          end_pos = state_mod.pos_eof(bufnr)
        end
      else
        -- "around": include trailing blank lines
        local trailing_end = end_row
        while trailing_end < line_count - 1 and is_blank(trailing_end + 1) do
          trailing_end = trailing_end + 1
        end

        if trailing_end > end_row then
          if trailing_end + 1 < line_count then
            end_pos = state_mod.pos_new(trailing_end + 1, 0)
          else
            end_pos = state_mod.pos_eof(bufnr)
          end
        else
          -- No trailing blank lines: include leading blank lines
          local leading_start = start_row
          while leading_start > 0 and is_blank(leading_start - 1) do
            leading_start = leading_start - 1
          end
          start_pos = state_mod.pos_new(leading_start, 0)
          if end_row + 1 < line_count then
            end_pos = state_mod.pos_new(end_row + 1, 0)
          else
            end_pos = state_mod.pos_eof(bufnr)
          end
        end
      end

      table.insert(new_ranges, state_mod.range_new(start_pos, end_pos))
    end
  end

  s.ranges, s.primary_index = state_mod.normalize_selection(bufnr, new_ranges, s.primary_index)
end

-- Select textobject inside / around (mi<obj>, ma<obj>)
function M.select_textobject(bufnr, obj_type, ch)
  if ch == "p" then
    M.select_paragraph(bufnr, obj_type)
    return
  end
  local s = state_mod.get_state(bufnr)
  local buf_text = movement_mod.get_buffer_text(bufnr)
  local new_ranges = {}

  for _, r in ipairs(s.ranges) do
    local cur_offset = state_mod.pos_to_offset(bufnr, state_mod.range_cursor(bufnr, r))
    local from_off = state_mod.pos_to_offset(bufnr, state_mod.range_from(r))
    local to_off = state_mod.pos_to_offset(bufnr, state_mod.range_to(r))

    if ch == "w" or ch == "W" then
      -- Word textobject
      local long = (ch == "W")
      local start_off, end_off = cur_offset, cur_offset
      while start_off > 0 do
        local _, _, prev_idx = char_mod.prev_char_at(buf_text, start_off)
        local c = string.sub(buf_text, prev_idx + 1, prev_idx + 1)
        if char_mod.is_whitespace(c) or char_mod.is_eol(c) then break end
        if not long and char_mod.categorize(c) ~= char_mod.categorize(string.sub(buf_text, cur_offset + 1, cur_offset + 1)) then break end
        start_off = prev_idx
      end
      while end_off < #buf_text do
        local c = string.sub(buf_text, end_off + 1, end_off + 1)
        if char_mod.is_whitespace(c) or char_mod.is_eol(c) then break end
        if not long and char_mod.categorize(c) ~= char_mod.categorize(string.sub(buf_text, cur_offset + 1, cur_offset + 1)) then break end
        end_off = end_off + 1
      end
      if obj_type == "around" then
        while end_off < #buf_text and char_mod.is_whitespace(string.sub(buf_text, end_off + 1, end_off + 1)) do
          end_off = end_off + 1
        end
      end
      local anchor = state_mod.offset_to_pos(bufnr, start_off)
      local head = state_mod.offset_to_pos(bufnr, end_off)
      table.insert(new_ranges, state_mod.range_new(anchor, head))
    else
      local open_pos, close_pos = nil, nil
      if ch == "m" then
        open_pos, close_pos = M.find_closest_pair(buf_text, from_off, to_off)
      else
        open_pos, close_pos = find_nth_pairs_pos(bufnr, buf_text, ch, r, 1)
      end

      if open_pos and close_pos then
        -- `open_pos`/`close_pos` are the selection's anchor and head, so a
        -- backward pair stays backward, exactly like Helix's textobject.
        local next_off = function(off)
          local p = state_mod.offset_to_pos(bufnr, off)
          return state_mod.pos_to_offset(bufnr, state_mod.next_grapheme_pos(bufnr, p))
        end
        local anchor_off, head_off
        if obj_type == "inside" then
          anchor_off = (open_pos < close_pos) and next_off(open_pos) or open_pos
          head_off = (open_pos < close_pos) and close_pos or next_off(close_pos)
        else
          anchor_off = (open_pos < close_pos) and open_pos or next_off(open_pos)
          head_off = (open_pos < close_pos) and next_off(close_pos) or close_pos
        end
        local anchor = state_mod.offset_to_pos(bufnr, anchor_off)
        local head = state_mod.offset_to_pos(bufnr, head_off)
        table.insert(new_ranges, state_mod.range_new(anchor, head))
      else
        table.insert(new_ranges, r)
      end
    end
  end

  s.ranges, s.primary_index = state_mod.normalize_selection(bufnr, new_ranges, s.primary_index)
end

-- Surround add (ms<char>)
function M.surround_add(bufnr, ch)
  local s = state_mod.get_state(bufnr)
  local pair = M.get_pair(ch)
  local open_ch, close_ch = pair[1], pair[2]
  local pair_len = #open_ch + #close_ch

  -- Read every position before editing: the pairs are then inserted from the
  -- end of the buffer backwards so the earlier offsets stay valid, while the
  -- resulting ranges are computed like Helix's surround_add (each one shifted
  -- by the pairs inserted before it, not by the ones inserted after it).
  local items = {}
  for i, r in ipairs(s.ranges) do
    local from_pos = state_mod.range_from(r)
    local to_pos = state_mod.range_to(r)
    table.insert(items, {
      idx = i,
      direction = state_mod.range_direction(r),
      from_off = state_mod.pos_to_offset(bufnr, from_pos),
      to_off = state_mod.pos_to_offset(bufnr, to_pos),
      from_pos = from_pos,
      to_pos = to_pos,
    })
  end
  table.sort(items, function(a, b) return a.from_off < b.from_off end)

  local to_at_eof = false
  for i = #items, 1, -1 do
    local item = items[i]
    if state_mod.pos_is_eof(bufnr, item.from_pos) then
      -- Helix surrounds a selection on its empty final line by adding the
      -- characters after the last line ending, so the document no longer ends
      -- with one (the final newline reappears when the file is written).
      vim.api.nvim_buf_set_lines(bufnr, -1, -1, false, { open_ch .. close_ch })
      to_at_eof = true
    else
      local to_pos = item.to_pos
      if state_mod.pos_is_eof(bufnr, to_pos) then
        -- The closing bracket lands after the last line ending, so the line it
        -- belongs to has to exist first.
        to_pos = state_mod.ensure_pos_line(bufnr, to_pos)
        to_at_eof = true
      end
      vim.api.nvim_buf_set_text(bufnr, to_pos.row, to_pos.col, to_pos.row, to_pos.col, { close_ch })
      vim.api.nvim_buf_set_text(bufnr, item.from_pos.row, item.from_pos.col, item.from_pos.row, item.from_pos.col, { open_ch })
    end
  end
  if to_at_eof then
    vim.bo[bufnr].endofline = false
  end

  local new_ranges = {}
  local offs = 0
  for _, item in ipairs(items) do
    local anchor = state_mod.offset_to_pos(bufnr, item.from_off + offs)
    local head = state_mod.offset_to_pos(bufnr, item.to_off + offs + pair_len)
    offs = offs + pair_len
    -- Helix keeps the selection's direction, so the cursor stays on the end
    -- it was on before the pair was added.
    new_ranges[item.idx] = state_mod.range_with_direction(
      state_mod.range_new(anchor, head),
      item.direction
    )
  end

  local final_ranges = {}
  for i = 1, #s.ranges do
    table.insert(final_ranges, new_ranges[i] or s.ranges[i])
  end
  s.ranges, s.primary_index = state_mod.normalize_selection(bufnr, final_ranges, s.primary_index)
  s.mode = "normal"
  s.submode = nil
end

-- Surround delete (md<char>)
function M.surround_delete(bufnr, ch)
  local s = state_mod.get_state(bufnr)
  local buf_text = movement_mod.get_buffer_text(bufnr)

  local edits = {}
  local new_ranges = {}
  for i, r in ipairs(s.ranges) do
    local from_off = state_mod.pos_to_offset(bufnr, state_mod.range_from(r))
    local to_off = state_mod.pos_to_offset(bufnr, state_mod.range_to(r))
    local open_pos, close_pos = nil, nil
    if ch == "m" then
      open_pos, close_pos = M.find_closest_pair(buf_text, from_off, to_off)
    else
      open_pos, close_pos = M.find_surrounding_pair_for_range(buf_text, from_off, to_off, ch)
    end
    if open_pos and close_pos then
      table.insert(edits, close_pos)
      table.insert(edits, open_pos)
      local new_a = state_mod.offset_to_pos(bufnr, open_pos)
      local new_h = state_mod.offset_to_pos(bufnr, math.max(open_pos, close_pos - 1))
      new_ranges[i] = state_mod.range_new(new_a, new_h)
    end
  end

  table.sort(edits, function(a, b) return a > b end)
  for _, off in ipairs(edits) do
    local pos = state_mod.offset_to_pos(bufnr, off)
    vim.api.nvim_buf_set_text(bufnr, pos.row, pos.col, pos.row, pos.col + 1, {})
  end

  local final_ranges = {}
  for i = 1, #s.ranges do
    table.insert(final_ranges, new_ranges[i] or s.ranges[i])
  end
  s.ranges, s.primary_index = state_mod.normalize_selection(bufnr, final_ranges, s.primary_index)

  s.mode = "normal"
  s.submode = nil
end

-- Surround replace (mr<from><to>)
function M.surround_replace(bufnr, from_ch, to_ch)
  local s = state_mod.get_state(bufnr)
  local buf_text = movement_mod.get_buffer_text(bufnr)
  local to_pair = M.get_pair(to_ch)
  local to_open, to_close = to_pair[1], to_pair[2]

  local edits = {}
  for _, r in ipairs(s.ranges) do
    local from_off = state_mod.pos_to_offset(bufnr, state_mod.range_from(r))
    local to_off = state_mod.pos_to_offset(bufnr, state_mod.range_to(r))
    local open_pos, close_pos = nil, nil
    if from_ch == "m" then
      open_pos, close_pos = M.find_closest_pair(buf_text, from_off, to_off)
    else
      open_pos, close_pos = M.find_surrounding_pair_for_range(buf_text, from_off, to_off, from_ch)
    end
    if open_pos and close_pos then
      table.insert(edits, { off = close_pos, ch = to_close })
      table.insert(edits, { off = open_pos, ch = to_open })
    end
  end

  table.sort(edits, function(a, b) return a.off > b.off end)
  for _, edit in ipairs(edits) do
    local pos = state_mod.offset_to_pos(bufnr, edit.off)
    vim.api.nvim_buf_set_text(bufnr, pos.row, pos.col, pos.row, pos.col + 1, { edit.ch })
  end

  s.mode = "normal"
  s.submode = nil
end

return M
