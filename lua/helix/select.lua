local state_mod = require("helix.state")
local char_mod = require("helix.char")
local indent_mod = require("helix.indent")

local M = {}

local visual_col = char_mod.visual_col
local col_at_visual = char_mod.col_at_visual

-- Collapse selections onto single cursors (;)
function M.collapse_selection(bufnr)
  local s = state_mod.get_state(bufnr)
  local new_ranges = {}
  for _, r in ipairs(s.ranges) do
    local cur = state_mod.range_cursor(bufnr, r)
    table.insert(new_ranges, state_mod.range_point(bufnr, cur))
  end
  s.ranges, s.primary_index = state_mod.normalize_selection(bufnr, new_ranges, s.primary_index)
end

-- Flip selection cursor and anchor (Alt-;)
function M.flip_selections(bufnr)
  local s = state_mod.get_state(bufnr)
  local new_ranges = {}
  for _, r in ipairs(s.ranges) do
    table.insert(new_ranges, state_mod.range_flip(r))
  end
  s.ranges = new_ranges
end

-- Ensure selections are forward (Alt-:)
function M.ensure_selections_forward(bufnr)
  local s = state_mod.get_state(bufnr)
  local new_ranges = {}
  for _, r in ipairs(s.ranges) do
    table.insert(new_ranges, state_mod.range_with_direction(r, "forward"))
  end
  s.ranges = new_ranges
end

-- Keep only primary selection (,)
function M.keep_primary_selection(bufnr)
  local s = state_mod.get_state(bufnr)
  local primary = s.ranges[s.primary_index] or s.ranges[1]
  s.ranges = { primary }
  s.primary_index = 1
end

-- Remove primary selection (Alt-,)
function M.remove_primary_selection(bufnr)
  local s = state_mod.get_state(bufnr)
  if #s.ranges <= 1 then
    return
  end
  table.remove(s.ranges, s.primary_index)
  if s.primary_index > #s.ranges then
    s.primary_index = 1
  end
end

-- Rotate primary selection index forward / backward () and ()
function M.rotate_selections_forward(bufnr, count)
  count = count or 1
  local s = state_mod.get_state(bufnr)
  local len = #s.ranges
  if len <= 1 then return end
  s.primary_index = ((s.primary_index - 1 + count) % len) + 1
end

function M.rotate_selections_backward(bufnr, count)
  count = count or 1
  local s = state_mod.get_state(bufnr)
  local len = #s.ranges
  if len <= 1 then return end
  s.primary_index = ((s.primary_index - 1 - (count % len) + len) % len) + 1
end

-- Duplicate cursor / selection onto next / prev line (C, Alt-C)
function M.copy_selection_on_line(bufnr, dir, count)
  count = count or 1
  local s = state_mod.get_state(bufnr)
  local nvim_lines = vim.api.nvim_buf_line_count(bufnr)
  -- Helix counts the empty line after the final newline as a line, so copies
  -- may land there (with a column of 0).
  local len_lines = nvim_lines + ((vim.bo[bufnr].endofline and nvim_lines > 0) and 1 or 0)
  local primary = s.ranges[s.primary_index]
  local new_ranges = {}
  for _, r in ipairs(s.ranges) do
    table.insert(new_ranges, r)
  end

  local primary_index = s.primary_index
  local function line_at(row)
    if row < nvim_lines then
      return vim.api.nvim_buf_get_lines(bufnr, row, row + 1, false)[1] or ""
    end
    return ""
  end

  for _, r in ipairs(s.ranges) do
    -- Helix works with the head position exclusive, so a selection ending at a
    -- line end is measured by its last character.
    local forward = state_mod.pos_cmp(r.anchor, r.head) < 0
    local anchor_pos = forward and r.anchor or state_mod.prev_grapheme_pos(bufnr, r.anchor)
    local head_pos = forward and state_mod.prev_grapheme_pos(bufnr, r.head) or r.head
    -- Helix copies the selection at the same *visual* columns, so tabs in one
    -- of the lines shift where the copy lands.
    local tab_width = indent_mod.tab_width()
    local anchor_vis = visual_col(line_at(anchor_pos.row), anchor_pos.col, tab_width)
    local head_vis = visual_col(line_at(head_pos.row), head_pos.col, tab_width)
    local height = math.max(anchor_pos.row, head_pos.row) - math.min(anchor_pos.row, head_pos.row) + 1
    local row_offset = (dir == "next") and height or -height

    local added = 0
    local step = 1
    while added < count do
      -- Helix saturates rows at 0 when copying upwards, so copies above the
      -- first line land on it.
      local target_from_row = anchor_pos.row + (step * row_offset)
      local target_to_row = head_pos.row + (step * row_offset)
      if dir ~= "next" then
        target_from_row = math.max(0, target_from_row)
        target_to_row = math.max(0, target_to_row)
      end

      if target_from_row >= len_lines or target_to_row >= len_lines then
        break
      end

      -- Lines that are too short do not get a copy.
      local from_line = line_at(target_from_row)
      local to_line = line_at(target_to_row)
      local from_col = col_at_visual(from_line, anchor_vis, tab_width)
      local to_col = col_at_visual(to_line, head_vis, tab_width)

      if visual_col(from_line, from_col, tab_width) == anchor_vis
        and visual_col(to_line, to_col, tab_width) == head_vis then
        local new_anchor = state_mod.pos_new(target_from_row, from_col)
        local new_head = state_mod.pos_new(target_to_row, to_col)
        -- Helix starts from a point at the anchor and puts the cursor on the
        -- head, which grows the anchor past its own grapheme when the copied
        -- selection runs backwards.
        local copy = state_mod.range_put_cursor(
          bufnr,
          state_mod.range_new(new_anchor, new_anchor),
          new_head,
          true
        )
        copy.old_visual_col = r.old_visual_col
        table.insert(new_ranges, copy)
        -- Helix moves the primary to the newly created copy.
        if r == primary then
          primary_index = #new_ranges
        end
        added = added + 1
      end

      -- Helix stops once both ends of the copy sit on the first line.
      if target_from_row == 0 and target_to_row == 0 then
        break
      end
      step = step + 1
    end
  end

  s.ranges, s.primary_index = state_mod.normalize_selection(bufnr, new_ranges, primary_index)
end

-- Split selections on newlines (Alt-s).
-- Helix's selection::split_on_newline rebuilds every piece with Range::new and
-- does not keep the direction (its source carries a "TODO: retain range
-- direction"), so a backward selection comes back forward. Each line ending in
-- the selection yields its content, an empty line yields a point, and the last
-- line only yields a piece when the selection extends into it.
function M.split_selection_on_newline(bufnr)
  local s = state_mod.get_state(bufnr)
  local line_count = vim.api.nvim_buf_line_count(bufnr)
  local new_ranges = {}

  for _, r in ipairs(s.ranges) do
    local from_pos = state_mod.range_from(r)
    local to_pos = state_mod.range_to(r)
    if state_mod.pos_eq(from_pos, to_pos) then
      -- Zero-width selections are kept as they are.
      table.insert(new_ranges, r)
    else
      -- A selection may end on Helix's empty final line, which has no buffer
      -- line of its own; the last real line then belongs to the pieces.
      local last_row = math.min(to_pos.row, line_count - 1)
      for row = from_pos.row, last_row do
        local line = vim.api.nvim_buf_get_lines(bufnr, row, row + 1, false)[1] or ""
        local col_start = (row == from_pos.row) and from_pos.col or 0
        local col_end
        if row < to_pos.row then
          col_end = #line
        else
          col_end = to_pos.col
        end
        if col_start < col_end or row < to_pos.row then
          -- Helix sets the split selection through set_selection, whose
          -- ensure_invariants widens an empty piece (e.g. a bare newline) to
          -- one grapheme again.
          table.insert(new_ranges, state_mod.range_min_width(bufnr, state_mod.range_new(
            state_mod.pos_new(row, col_start),
            state_mod.pos_new(row, col_end)
          )))
        end
      end
    end
  end

  -- Helix resets the primary selection to the first range.
  s.ranges, s.primary_index = state_mod.normalize_selection(bufnr, new_ranges, 1)
end

local function make_matcher(pattern)
  -- 1. If pattern contains Lua pattern escapes like %d, %w, %s, %p, %a, %x, %c
  if pattern:find("%%[adlspwxcADLSPWXC]") then
    return function(text, from_1based)
      local ok, s, e = pcall(string.find, text, pattern, from_1based)
      if ok and s and e then
        return s - 1, e
      end
      return nil, nil
    end
  end

  -- 2. Try vim.regex with \v (Helix/Rust regex semantics: \d, \w, +, etc.)
  local ok_v, regex_v = pcall(vim.regex, "\\v" .. pattern)
  if ok_v and regex_v then
    return function(text, from_1based)
      local sub = text:sub(from_1based)
      local ms, me = regex_v:match_str(sub)
      if ms and me then
        return from_1based - 1 + ms, from_1based - 1 + me
      end
      return nil, nil
    end
  end

  -- 3. Try standard vim.regex
  local ok, regex = pcall(vim.regex, pattern)
  if ok and regex then
    return function(text, from_1based)
      local sub = text:sub(from_1based)
      local ms, me = regex:match_str(sub)
      if ms and me then
        return from_1based - 1 + ms, from_1based - 1 + me
      end
      return nil, nil
    end
  end

  -- 4. Fallback to Lua pattern
  return function(text, from_1based)
    local ok, s, e = pcall(string.find, text, pattern, from_1based)
    if ok and s and e then
      return s - 1, e
    end
    return nil, nil
  end
end

-- Select regex inside selections (s)
function M.select_regex(bufnr, pattern)
  if not pattern or #pattern == 0 then return end
  local s = state_mod.get_state(bufnr)
  local new_ranges = {}
  local matcher = make_matcher(pattern)

  for _, r in ipairs(s.ranges) do
    local from_pos = state_mod.range_from(r)
    local to_pos = state_mod.range_to(r)
    local text = state_mod.get_text_range(bufnr, from_pos, to_pos)
    local base_offset = state_mod.pos_to_offset(bufnr, from_pos)

    local cur_idx = 1
    while cur_idx <= #text do
      local m_start, m_end = matcher(text, cur_idx)
      if not m_start then break end

      local abs_start = base_offset + m_start
      local abs_end = base_offset + m_end
      local new_anchor = state_mod.offset_to_pos(bufnr, abs_start)
      local new_head = state_mod.offset_to_pos(bufnr, abs_end)
      table.insert(new_ranges, state_mod.range_new(new_anchor, new_head))

      if m_end <= m_start then
        cur_idx = cur_idx + 1
      else
        cur_idx = m_end + 1
      end
    end
  end

  if #new_ranges > 0 then
    s.ranges, s.primary_index = state_mod.normalize_selection(bufnr, new_ranges, s.primary_index)
  end
end

-- Split selections on regex (S)
function M.split_selection(bufnr, pattern)
  if not pattern or #pattern == 0 then return end
  local s = state_mod.get_state(bufnr)
  local new_ranges = {}
  local matcher = make_matcher(pattern)

  for _, r in ipairs(s.ranges) do
    local from_pos = state_mod.range_from(r)
    local to_pos = state_mod.range_to(r)
    local text = state_mod.get_text_range(bufnr, from_pos, to_pos)
    local base_offset = state_mod.pos_to_offset(bufnr, from_pos)

    local cur_idx = 1
    local cur_from = 0
    while cur_idx <= #text do
      local m_start, m_end = matcher(text, cur_idx)
      if not m_start then break end

      if m_start > cur_from then
        local anchor = state_mod.offset_to_pos(bufnr, base_offset + cur_from)
        local head = state_mod.offset_to_pos(bufnr, base_offset + m_start)
        table.insert(new_ranges, state_mod.range_new(anchor, head))
      end

      cur_from = m_end
      if m_end <= m_start then
        cur_idx = cur_idx + 1
      else
        cur_idx = m_end + 1
      end
    end

    if cur_from < #text then
      local anchor = state_mod.offset_to_pos(bufnr, base_offset + cur_from)
      local head = state_mod.offset_to_pos(bufnr, base_offset + #text)
      table.insert(new_ranges, state_mod.range_new(anchor, head))
    end
  end

  if #new_ranges > 0 then
    s.ranges, s.primary_index = state_mod.normalize_selection(bufnr, new_ranges, s.primary_index)
  end
end

-- Keep / Remove selections matching regex (K, Alt-K)
function M.filter_selections(bufnr, pattern, remove)
  if not pattern or #pattern == 0 then return end
  local s = state_mod.get_state(bufnr)
  local new_ranges = {}
  local matcher = make_matcher(pattern)

  for _, r in ipairs(s.ranges) do
    local from_pos = state_mod.range_from(r)
    local to_pos = state_mod.range_to(r)
    local text = state_mod.get_text_range(bufnr, from_pos, to_pos)
    local m_start, _ = matcher(text, 1)
    local is_match = (m_start ~= nil)

    if remove then
      if not is_match then
        table.insert(new_ranges, r)
      end
    else
      if is_match then
        table.insert(new_ranges, r)
      end
    end
  end

  if #new_ranges > 0 then
    s.ranges, s.primary_index = state_mod.normalize_selection(bufnr, new_ranges, s.primary_index)
  end
end

-- Trim whitespace from selections (_), like Helix's trim_selections: empty and
-- all-whitespace selections are dropped rather than kept as a point.
function M.trim_selections(bufnr)
  local s = state_mod.get_state(bufnr)
  local new_ranges = {}

  for _, r in ipairs(s.ranges) do
    local from_pos = state_mod.range_from(r)
    local to_pos = state_mod.range_to(r)
    -- Helix filters out zero-width selections.
    if not state_mod.pos_eq(from_pos, to_pos) then
      local text = state_mod.get_text_range(bufnr, from_pos, to_pos)
      local lead_trim = text:match("^%s*") or ""
      -- An all-whitespace selection yields nothing.
      if #lead_trim < #text then
        local trail_trim = text:match("%s*$") or ""
        local base_offset = state_mod.pos_to_offset(bufnr, from_pos)
        local anchor = state_mod.offset_to_pos(bufnr, base_offset + #lead_trim)
        local head = state_mod.offset_to_pos(bufnr, base_offset + #text - #trail_trim)
        table.insert(new_ranges, state_mod.range_with_direction(
          state_mod.range_new(anchor, head), state_mod.range_direction(r)))
      end
    end
  end

  if #new_ranges > 0 then
    -- Helix keeps the primary on the range overlapping the old primary.
    local primary = s.ranges[s.primary_index] or s.ranges[1]
    local idx = #new_ranges
    for i, r in ipairs(new_ranges) do
      if state_mod.range_overlaps(r, primary) then
        idx = i
        break
      end
    end
    s.ranges, s.primary_index = state_mod.normalize_selection(bufnr, new_ranges, idx)
  else
    -- Helix falls back to a single cursor when nothing is left.
    M.collapse_selection(bufnr)
    M.keep_primary_selection(bufnr)
  end
end

-- Align selections in columns (&), ported from Helix's align_selections:
-- spaces are inserted before each selection's start so the k-th selection of
-- every line shares a visual column, and multi-line selections abort it.
function M.align_selections(bufnr)
  local s = state_mod.get_state(bufnr)
  local tab_width = indent_mod.tab_width()
  local line_count = vim.api.nvim_buf_line_count(bufnr)

  -- Helix reports an error and leaves the buffer alone in this case.
  for _, r in ipairs(s.ranges) do
    if r.anchor.row ~= r.head.row then
      return
    end
  end

  local function line_at(row)
    if row < line_count then
      return vim.api.nvim_buf_get_lines(bufnr, row, row + 1, false)[1] or ""
    end
    return ""
  end

  -- Helix's column_widths: entry k holds the k-th selection of every run of
  -- selections sharing a line, keyed by their visual cursor column.
  local columns = {}
  local last_row = nil
  local col_idx = 0
  for _, r in ipairs(s.ranges) do
    local row = r.head.row
    if row == last_row then
      col_idx = col_idx + 1
    else
      col_idx = 0
      last_row = row
    end
    columns[col_idx + 1] = columns[col_idx + 1] or {}
    table.insert(columns[col_idx + 1], {
      from_off = state_mod.pos_to_offset(bufnr, state_mod.range_from(r)),
      col = visual_col(line_at(row), r.head.col, tab_width),
    })
  end

  -- Helix's `offs`: spaces already inserted on the line group of each entry.
  local offs = {}
  local insertions = {}
  for _, entries in ipairs(columns) do
    local max_col = 0
    for i, e in ipairs(entries) do
      max_col = math.max(max_col, e.col + (offs[i] or 0))
    end
    for i, e in ipairs(entries) do
      local pad = max_col - (e.col + (offs[i] or 0))
      if pad > 0 then
        offs[i] = (offs[i] or 0) + pad
        table.insert(insertions, { off = e.from_off, pad = pad })
      end
    end
  end

  if #insertions > 0 then
    table.sort(insertions, function(a, b) return a.off < b.off end)

    -- Snapshot the selection offsets while they still describe the unchanged
    -- text, then map them like Helix's ChangeSet: both ends of a range keep
    -- their text and move past the spaces inserted at or before them.
    local pre = {}
    for i, r in ipairs(s.ranges) do
      pre[i] = {
        anchor = state_mod.pos_to_offset(bufnr, r.anchor),
        head = state_mod.pos_to_offset(bufnr, r.head),
      }
    end

    local text = state_mod.get_text(bufnr)
    for i = #insertions, 1, -1 do
      local ins = insertions[i]
      text = text:sub(1, ins.off) .. string.rep(" ", ins.pad) .. text:sub(ins.off + 1)
    end
    state_mod.set_text(bufnr, text)

    local function map_offset(off)
      local shift = 0
      for _, ins in ipairs(insertions) do
        if ins.off > off then break end
        shift = shift + ins.pad
      end
      return off + shift
    end

    local new_ranges = {}
    for i, r in ipairs(s.ranges) do
      table.insert(new_ranges, state_mod.range_new(
        state_mod.offset_to_pos(bufnr, map_offset(pre[i].anchor)),
        state_mod.offset_to_pos(bufnr, map_offset(pre[i].head))
      ))
    end
    s.ranges, s.primary_index = state_mod.normalize_selection(bufnr, new_ranges, s.primary_index)
  end

  -- Helix exits select mode after aligning.
  s.mode = "normal"
  s.submode = nil
end

-- Rotate selection contents (Alt-), Alt-()
function M.rotate_selection_contents(bufnr, dir)
  local s = state_mod.get_state(bufnr)
  if #s.ranges <= 1 then return end

  local fragments = {}
  for _, r in ipairs(s.ranges) do
    local from_pos = state_mod.range_from(r)
    local to_pos = state_mod.range_to(r)
    table.insert(fragments, state_mod.get_text_range(bufnr, from_pos, to_pos))
  end

  if dir == "forward" then
    local last = table.remove(fragments)
    table.insert(fragments, 1, last)
  else
    local first = table.remove(fragments, 1)
    table.insert(fragments, first)
  end

  -- Apply rotated contents backwards by offset so positions don't shift
  local new_ranges = {}
  for i = #s.ranges, 1, -1 do
    local r = s.ranges[i]
    local from_pos = state_mod.range_from(r)
    local to_pos = state_mod.range_to(r)
    local replacement_lines = vim.split(fragments[i], "\n", { plain = true })
    vim.api.nvim_buf_set_text(bufnr, from_pos.row, from_pos.col, to_pos.row, to_pos.col, replacement_lines)

    local end_row = from_pos.row + #replacement_lines - 1
    local end_col = (#replacement_lines == 1) and (from_pos.col + #replacement_lines[1]) or #replacement_lines[#replacement_lines]
    local new_to_pos = state_mod.pos_new(end_row, end_col)
    new_ranges[i] = state_mod.range_new(from_pos, new_to_pos)
  end

  local final_ranges = {}
  for i = 1, #s.ranges do
    table.insert(final_ranges, new_ranges[i])
  end
  s.ranges, s.primary_index = state_mod.normalize_selection(bufnr, final_ranges, s.primary_index)
end

-- Syntax tree node selection expand (Alt-o)
function M.expand_selection(bufnr)
  local s = state_mod.get_state(bufnr)
  s.tree_history = s.tree_history or {}
  local prev_snapshot = {}
  for _, r in ipairs(s.ranges) do
    table.insert(prev_snapshot, state_mod.range_clone(r))
  end

  local new_ranges = {}
  local has_ts = pcall(function() return vim.treesitter.get_parser(bufnr) end)

  for _, r in ipairs(s.ranges) do
    local from_pos = state_mod.range_from(r)
    local to_pos = state_mod.range_to(r)
    local expanded = nil

    if has_ts then
      local ok, node = pcall(vim.treesitter.get_node, { bufnr = bufnr, pos = { from_pos.row, from_pos.col } })
      if ok and node then
        local curr = node
        while curr do
          local sr, sc, er, ec = curr:range()
          local n_from = state_mod.pos_new(sr, sc)
          local n_to = state_mod.pos_new(er, ec)
          if state_mod.pos_cmp(n_from, from_pos) < 0 or state_mod.pos_cmp(n_to, to_pos) > 0 then
            expanded = state_mod.range_new(n_from, n_to)
            break
          end
          curr = curr:parent()
        end
      end
    end

    if not expanded then
      -- Fallback: word -> line -> buffer
      if not state_mod.pos_eq(state_mod.pos_new(from_pos.row, 0), from_pos) or to_pos.row == from_pos.row then
        local start = state_mod.pos_new(from_pos.row, 0)
        local finish = state_mod.line_start(bufnr, to_pos.row + 1)
        expanded = state_mod.range_new(start, finish)
      else
        expanded = state_mod.range_new(state_mod.pos_new(0, 0), state_mod.pos_eof(bufnr))
      end
    end

    table.insert(new_ranges, expanded or r)
  end

  table.insert(s.tree_history, prev_snapshot)
  s.ranges, s.primary_index = state_mod.normalize_selection(bufnr, new_ranges, s.primary_index)
end

-- Syntax tree node selection shrink (Alt-i)
function M.shrink_selection(bufnr)
  local s = state_mod.get_state(bufnr)
  if s.tree_history and #s.tree_history > 0 then
    local prev = table.remove(s.tree_history)
    s.ranges = prev
    s.primary_index = math.min(s.primary_index or 1, #s.ranges)
  end
end

return M
