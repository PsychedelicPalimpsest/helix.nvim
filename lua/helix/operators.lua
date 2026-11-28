local state_mod = require("helix.state")
local insert_mod = require("helix.insert")
local indent_mod = require("helix.indent")

local M = {}

-- Delete selections (d, Alt-d)
function M.delete_selection(bufnr, yank, reg)
  local s = state_mod.get_state(bufnr)
  reg = reg or s.register or '"'

  -- 1. Yank if requested and not to blackhole register '_'
  if yank and reg ~= "_" then
    local fragments = {}
    for _, r in ipairs(s.ranges) do
      local from_pos = state_mod.range_from(r)
      local to_pos = state_mod.range_to(r)
      table.insert(fragments, state_mod.get_text_range(bufnr, from_pos, to_pos))
    end
    s.registers[reg] = fragments
    -- Set Neovim register as well for interoperability
    pcall(vim.fn.setreg, reg, table.concat(fragments, "\n"))
  end

  -- 2. Collect deletion spans in original buffer coordinates. Positions are
  -- resolved up front because the buffer is mutated below.
  local spans = {}
  local range_starts = {}
  for i, r in ipairs(s.ranges) do
    local from_pos = state_mod.range_from(r)
    local to_pos = state_mod.range_to(r)
    local from_off = state_mod.pos_to_offset(bufnr, from_pos)
    local to_off = state_mod.pos_to_offset(bufnr, to_pos)
    range_starts[i] = from_off
    if to_off > from_off then
      table.insert(spans, { from_off = from_off, to_off = to_off, from_pos = from_pos, to_pos = to_pos })
    end
  end
  table.sort(spans, function(a, b) return a.from_off < b.from_off end)

  -- 3. Remove every span from the text in one pass. Deleting them separately
  -- through buffer positions would fuse the line boundaries Helix keeps apart
  -- (and could not express removing the final newline at all).
  if #spans > 0 then
    local text = state_mod.get_text(bufnr)
    local pieces = {}
    local cursor = 0
    for _, span in ipairs(spans) do
      table.insert(pieces, string.sub(text, cursor + 1, span.from_off))
      cursor = span.to_off
    end
    table.insert(pieces, string.sub(text, cursor + 1))
    state_mod.set_text(bufnr, table.concat(pieces))
  end

  -- 4. Map cursor positions through the deletions, like Helix's ChangeSet::map_pos:
  -- a position inside a deleted span, or at its end, collapses to its start.
  local function map_offset(off)
    local removed = 0
    for _, span in ipairs(spans) do
      if off < span.from_off then
        break
      end
      if off <= span.to_off then
        return span.from_off - removed
      end
      removed = removed + (span.to_off - span.from_off)
    end
    return off - removed
  end

  -- 5. Rebuild selections at the deletion sites
  local new_ranges = {}
  for i = 1, #s.ranges do
    local p = state_mod.offset_to_pos(bufnr, map_offset(range_starts[i] or 0))
    local collapsed = state_mod.range_new(p, p)
    table.insert(new_ranges, state_mod.range_min_width(bufnr, collapsed))
  end

  s.ranges, s.primary_index = state_mod.normalize_selection(bufnr, new_ranges, s.primary_index)
  s.mode = "normal"
  s.submode = nil
end

-- Change selection (c, Alt-c): delete selection and enter insert mode.
-- When every selection covers whole lines, Helix replaces them with a new
-- (indented) line instead of pulling the following line up.
function M.change_selection(bufnr, yank, reg)
  local s = state_mod.get_state(bufnr)
  local only_whole_lines = #s.ranges > 0
  for _, r in ipairs(s.ranges) do
    if not state_mod.range_is_linewise(bufnr, r) then
      only_whole_lines = false
      break
    end
  end

  M.delete_selection(bufnr, yank, reg)
  if only_whole_lines then
    insert_mod.open_above_selections(bufnr)
    s.last_insert_kind = "c"
  else
    insert_mod.enter_insert(bufnr, "i")
    -- `change` keeps `insert`'s cursor placement but collapses to a single
    -- forward cursor on exit, so drop the selection mapping `i` would apply.
    s.insert_meta = nil
    s.last_insert_kind = "c"
  end
end

-- Yank selection (y)
function M.yank(bufnr, reg)
  local s = state_mod.get_state(bufnr)
  reg = reg or s.register or '"'
  local fragments = {}
  for _, r in ipairs(s.ranges) do
    local from_pos = state_mod.range_from(r)
    local to_pos = state_mod.range_to(r)
    table.insert(fragments, state_mod.get_text_range(bufnr, from_pos, to_pos))
  end
  s.registers[reg] = fragments
  pcall(vim.fn.setreg, reg, table.concat(fragments, "\n"))
  s.mode = "normal"
  s.submode = nil
end

-- Paste after or before selection (p, P)
function M.paste(bufnr, action, reg, count)
  count = count or 1
  local s = state_mod.get_state(bufnr)
  reg = reg or s.register or '"'
  local fragments = s.registers[reg]
  if not fragments or #fragments == 0 then
    local function nothing_to_paste()
      -- Helix exits select mode even when the register holds nothing.
      s.mode = "normal"
      s.submode = nil
    end
    if reg == "+" or reg == "*" then
      local content = vim.fn.getreg(reg)
      if content and #content > 0 then
        fragments = { content }
      else
        nothing_to_paste()
        return
      end
    else
      nothing_to_paste()
      return
    end
  end

  -- Repeat by count
  local repeated_fragments = {}
  for _, f in ipairs(fragments) do
    table.insert(repeated_fragments, string.rep(f, count))
  end
  fragments = repeated_fragments

  -- A value that ends with a line ending makes the whole paste linewise.
  local linewise = false
  for _, f in ipairs(fragments) do
    if f:sub(-1) == "\n" then
      linewise = true
      break
    end
  end

  local line_count = vim.api.nvim_buf_line_count(bufnr)
  local inserts = {}
  for i, r in ipairs(s.ranges) do
    local pos
    if linewise and action == "after" then
      local _, last_line = state_mod.range_line_range(bufnr, r)
      pos = state_mod.pos_new(math.min(last_line + 1, line_count), 0)
    elseif linewise then
      local first_line = state_mod.range_line_range(bufnr, r)
      pos = state_mod.pos_new(first_line, 0)
    else
      pos = (action == "after") and state_mod.range_to(r) or state_mod.range_from(r)
    end
    inserts[i] = {
      range = r,
      pos = pos,
      offset = state_mod.pos_to_offset(bufnr, pos),
      -- Extra selections repeat the last register value, like Helix.
      text = fragments[i] or fragments[#fragments],
    }
  end

  -- Apply from the end of the buffer so earlier offsets stay valid, and make
  -- each pasted fragment the new selection (Helix does the same in normal mode).
  local order = {}
  for i, ins in ipairs(inserts) do
    order[i] = { ins = ins, idx = i }
  end
  table.sort(order, function(a, b) return a.ins.offset > b.ins.offset end)

  -- In select mode Helix does not select the pasted text: the existing
  -- selections are mapped through the insertion and select mode then ends.
  local was_select = (s.mode == "select")
  local before = nil
  if was_select then
    before = {}
    for i, r in ipairs(s.ranges) do
      before[i] = {
        a_off = state_mod.pos_to_offset(bufnr, r.anchor),
        h_off = state_mod.pos_to_offset(bufnr, r.head),
        cmp = state_mod.pos_cmp(r.anchor, r.head),
      }
    end
  end

  -- Insert the fragments as plain text edits, highest offset first so the
  -- earlier offsets stay valid. This keeps line endings and the document's
  -- final-newline state exactly as Helix's transaction leaves them.
  for _, item in ipairs(order) do
    local ins = item.ins
    if #ins.text > 0 then
      local text = state_mod.get_text(bufnr)
      state_mod.set_text(bufnr, text:sub(1, ins.offset) .. ins.text .. text:sub(ins.offset + 1))
    end
  end

  -- Each pasted fragment becomes the new selection, shifted past the
  -- fragments inserted before it (Helix only does this outside select mode).
  local ascending = {}
  for i, item in ipairs(order) do
    ascending[i] = item
  end
  table.sort(ascending, function(a, b) return a.ins.offset < b.ins.offset end)
  local shift = 0
  local new_ranges = {}
  for _, item in ipairs(ascending) do
    local ins = item.ins
    local start = state_mod.offset_to_pos(bufnr, ins.offset + shift)
    local finish = state_mod.offset_to_pos(bufnr, ins.offset + shift + #ins.text)
    shift = shift + #ins.text
    local new_r = state_mod.range_new(start, finish)
    new_ranges[item.idx] = state_mod.range_with_direction(new_r, state_mod.range_direction(ins.range))
  end

  if was_select then
    -- Map each old selection through the insertions like Helix's Range::map:
    -- the anchor of a forward range sticks after the inserted text, its head
    -- sticks before it (and the other way round for a backward range).
    local changes = {}
    for _, ins in ipairs(inserts) do
      table.insert(changes, { pos = ins.offset, len = #ins.text })
    end
    table.sort(changes, function(a, b) return a.pos < b.pos end)
    local function map_pos(off, after)
      local shift = 0
      for _, ch in ipairs(changes) do
        if off < ch.pos then break end
        if off == ch.pos then
          return ch.pos + shift + (after and ch.len or 0)
        end
        shift = shift + ch.len
      end
      return off + shift
    end

    local mapped = {}
    for i, item in ipairs(before) do
      local a_after, h_after
      if item.cmp < 0 then
        a_after, h_after = true, false
      elseif item.cmp > 0 then
        a_after, h_after = false, true
      else
        a_after, h_after = true, true
      end
      mapped[i] = state_mod.range_new(
        state_mod.offset_to_pos(bufnr, map_pos(item.a_off, a_after)),
        state_mod.offset_to_pos(bufnr, map_pos(item.h_off, h_after))
      )
    end
    s.ranges, s.primary_index = state_mod.normalize_selection(bufnr, mapped, s.primary_index)
  else
    s.ranges, s.primary_index = state_mod.normalize_selection(bufnr, new_ranges, s.primary_index)
  end
  s.mode = "normal"
  s.submode = nil
end

-- Helix runs a batch of replacements as one ChangeSet and merges adjacent
-- changes into a single one (ChangeSet::insert composes into the previous
-- replacement). `reps` entries need from_off, to_off and text, sorted by
-- from_off.
local function merged_replacements(reps)
  local changes = {}
  for _, rep in ipairs(reps) do
    local last = changes[#changes]
    if last and last.to == rep.from_off then
      last.to = rep.to_off
      last.ins = last.ins + #rep.text
    else
      table.insert(changes, { from = rep.from_off, to = rep.to_off, ins = #rep.text })
    end
  end
  return changes
end

-- Move one endpoint through the changes the way ChangeSet::map_pos does. A
-- position at the start of a change stays in front of it; inside one it goes
-- to the start (assoc "before") or past the inserted text ("after"), keeping
-- its offset inside an exact-size replacement (the sticky assocs).
local function map_replace_offset(changes, off, after)
  local shift = 0
  for _, ch in ipairs(changes) do
    if off < ch.from then break end
    if off == ch.from then return ch.from + shift end
    if off < ch.to then
      if after then
        if ch.to - ch.from == ch.ins then
          return ch.from + shift + (off - ch.from)
        end
        return ch.from + shift + ch.ins
      end
      return ch.from + shift
    end
    if off == ch.to then
      return ch.from + shift + ch.ins
    end
    shift = shift + ch.ins - (ch.to - ch.from)
  end
  return off + shift
end

-- Snapshot where the selections were before the replacements (offsets into the
-- unchanged text).
local function snapshot_offsets(bufnr, ranges)
  local pre = {}
  for i, r in ipairs(ranges) do
    pre[i] = {
      cmp = state_mod.pos_cmp(r.anchor, r.head),
      a_off = state_mod.pos_to_offset(bufnr, r.anchor),
      h_off = state_mod.pos_to_offset(bufnr, r.head),
    }
  end
  return pre
end

-- Map the snapshotted selections through the replacements. Helix's
-- Selection::map moves the anchor of a forward range with Assoc::AfterSticky
-- and its head with Assoc::BeforeSticky (swapped for backward ranges), so the
-- head sticks to the start of a replacement and adjacent selections collapse
-- against the merged change. Call this after the text has been replaced.
local function mapped_ranges(bufnr, pre, changes)
  local mapped = {}
  for i, p in ipairs(pre) do
    local a_off, h_off
    if p.cmp == 0 then
      a_off = map_replace_offset(changes, p.a_off, true)
      h_off = map_replace_offset(changes, p.h_off, true)
    elseif p.cmp < 0 then
      a_off = map_replace_offset(changes, p.a_off, true)
      h_off = map_replace_offset(changes, p.h_off, false)
    else
      h_off = map_replace_offset(changes, p.h_off, true)
      a_off = map_replace_offset(changes, p.a_off, false)
    end
    mapped[i] = state_mod.range_new(
      state_mod.offset_to_pos(bufnr, a_off),
      state_mod.offset_to_pos(bufnr, h_off)
    )
  end
  return mapped
end

-- Replace characters in selection with ch (r<char>)
function M.replace_char(bufnr, ch)
  local s = state_mod.get_state(bufnr)

  -- Collect every replacement in original coordinates first: replacements can
  -- change the text length (a line ending collapses into one character), so
  -- the selections have to be mapped over the combined change.
  local reps = {}
  for i, r in ipairs(s.ranges) do
    local from_pos = state_mod.range_from(r)
    local to_pos = state_mod.range_to(r)
    local text = state_mod.get_text_range(bufnr, from_pos, to_pos)
    if #text > 0 then
      -- Helix replaces every grapheme of the selection, newlines included.
      local replaced = text:gsub("[%z\1-\127\194-\244][\128-\191]*", ch)
      table.insert(reps, {
        idx = i,
        from_off = state_mod.pos_to_offset(bufnr, from_pos),
        to_off = state_mod.pos_to_offset(bufnr, to_pos),
        from_pos = from_pos,
        to_pos = to_pos,
        text = replaced,
      })
    end
  end
  table.sort(reps, function(a, b) return a.from_off < b.from_off end)

  local changes = merged_replacements(reps)
  local pre = snapshot_offsets(bufnr, s.ranges)

  for i = #reps, 1, -1 do
    local rep = reps[i]
    local rep_lines = vim.split(rep.text, "\n", { plain = true })
    state_mod.replace_range(bufnr, rep.from_pos, rep.to_pos, rep_lines)
  end

  local new_ranges = mapped_ranges(bufnr, pre, changes)
  for i, r in ipairs(new_ranges) do
    -- Helix sets the mapped selection through set_selection, whose
    -- ensure_invariants widens an empty range to one grapheme again.
    new_ranges[i] = state_mod.range_min_width(bufnr, r)
  end
  s.ranges, s.primary_index = state_mod.normalize_selection(bufnr, new_ranges, s.primary_index)

  s.mode = "normal"
  s.submode = nil
end

-- Replace selection with yanked text (R)
function M.replace_with_yanked(bufnr, reg)
  local s = state_mod.get_state(bufnr)
  reg = reg or s.register or '"'
  local fragments = s.registers[reg]
  if not fragments or #fragments == 0 then
    if reg == "+" or reg == "*" then
      local content = vim.fn.getreg(reg)
      if content and #content > 0 then
        fragments = { content }
      end
    end
    if not fragments or #fragments == 0 then
      -- Helix exits select mode even when the register holds nothing.
      s.mode = "normal"
      s.submode = nil
      return
    end
  end

  -- Helix replaces each non-empty selection with the register value verbatim,
  -- so line endings in the fragment are not re-expanded into buffer lines.
  local reps = {}
  for i, r in ipairs(s.ranges) do
    local from_off = state_mod.pos_to_offset(bufnr, state_mod.range_from(r))
    local to_off = state_mod.pos_to_offset(bufnr, state_mod.range_to(r))
    if to_off > from_off then
      table.insert(reps, {
        idx = i,
        from_off = from_off,
        to_off = to_off,
        text = fragments[i] or fragments[#fragments] or "",
      })
    end
  end

  if #reps > 0 then
    table.sort(reps, function(a, b) return a.from_off < b.from_off end)
    local text = state_mod.get_text(bufnr)
    local pieces = {}
    local cursor = 0
    local out_len = 0
    for _, rep in ipairs(reps) do
      local kept = string.sub(text, cursor + 1, rep.from_off)
      table.insert(pieces, kept)
      out_len = out_len + #kept
      rep.new_from = out_len
      table.insert(pieces, rep.text)
      out_len = out_len + #rep.text
      cursor = rep.to_off
    end
    table.insert(pieces, string.sub(text, cursor + 1))
    state_mod.set_text(bufnr, table.concat(pieces))

    -- Helix maps the selections through the change, which leaves each one
    -- covering the text it was replaced with.
    local new_ranges = {}
    for _, rep in ipairs(reps) do
      local from_pos = state_mod.offset_to_pos(bufnr, rep.new_from)
      local to_pos = state_mod.offset_to_pos(bufnr, rep.new_from + #rep.text)
      new_ranges[rep.idx] = state_mod.range_min_width(bufnr, state_mod.range_new(from_pos, to_pos))
    end
    for i, r in ipairs(s.ranges) do
      new_ranges[i] = new_ranges[i] or r
    end
    s.ranges, s.primary_index = state_mod.normalize_selection(bufnr, new_ranges, s.primary_index)
  end
  s.mode = "normal"
  s.submode = nil
end

-- Switch case (~, `, Alt-`)
function M.switch_case(bufnr, action)
  local s = state_mod.get_state(bufnr)
  -- Helix exits select mode after a case transformation.
  s.mode = "normal"
  local reps = {}
  for i, r in ipairs(s.ranges) do
    local from_pos = state_mod.range_from(r)
    local to_pos = state_mod.range_to(r)
    local text = state_mod.get_text_range(bufnr, from_pos, to_pos)
    if #text == 0 then goto continue end
    local result = ""
    if action == "lower" then
      result = string.lower(text)
    elseif action == "upper" then
      result = string.upper(text)
    else
      -- Toggle case
      for i = 1, #text do
        local c = text:sub(i, i)
        if c:match("%u") then
          result = result .. c:lower()
        elseif c:match("%l") then
          result = result .. c:upper()
        else
          result = result .. c
        end
      end
    end
    table.insert(reps, {
      idx = i,
      from_pos = from_pos,
      to_pos = to_pos,
      from_off = state_mod.pos_to_offset(bufnr, from_pos),
      to_off = state_mod.pos_to_offset(bufnr, to_pos),
      text = result,
    })
    ::continue::
  end

  if #reps == 0 then return end
  table.sort(reps, function(a, b) return a.from_off < b.from_off end)

  -- Helix switches case with a change per selection (change_by_selection) and
  -- then maps the selection through it, so the head of each range ends up on
  -- the start of the replaced text instead of after it.
  local changes = merged_replacements(reps)
  local pre = snapshot_offsets(bufnr, s.ranges)
  for i = #reps, 1, -1 do
    local rep = reps[i]
    state_mod.replace_range(bufnr, rep.from_pos, rep.to_pos,
      vim.split(rep.text, "\n", { plain = true }))
  end

  local new_ranges = mapped_ranges(bufnr, pre, changes)
  for i, r in ipairs(new_ranges) do
    new_ranges[i] = state_mod.range_min_width(bufnr, r)
  end
  s.ranges, s.primary_index = state_mod.normalize_selection(bufnr, new_ranges, s.primary_index)
end

-- Indent / Unindent (>, <) matching Helix commands::indent / unindent
function M.indent(bufnr, count, unindent)
  count = count or 1
  local s = state_mod.get_state(bufnr)
  local lines = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)
  local unit = indent_mod.unit(bufnr)
  local indent_width = count * indent_mod.width(bufnr)
  local tab_width = indent_mod.tab_width()

  local affected_rows = {}
  for _, r in ipairs(s.ranges) do
    local start_row, end_row = state_mod.range_line_range(bufnr, r)
    for row = start_row, end_row do
      affected_rows[row] = true
    end
  end

  local line_shifts = {}
  for row, _ in pairs(affected_rows) do
    local line = lines[row + 1]
    if line and #line > 0 then
      if unindent then
        local width = 0
        local pos = 0
        for i = 1, #line do
          local c = line:sub(i, i)
          if c == " " then
            width = width + 1
          elseif c == "\t" then
            width = (math.floor(width / tab_width) + 1) * tab_width
          else
            break
          end
          pos = pos + 1
          if width >= indent_width then break end
        end
        if pos > 0 then
          lines[row + 1] = line:sub(pos + 1)
          line_shifts[row] = -pos
        end
      else
        local is_blank = line:match("^%s*$") ~= nil
        if not is_blank then
          local prefix = unit:rep(count)
          -- With space indentation Helix trims the leading whitespace modulo
          -- the indent width off the inserted unit, so a partially indented
          -- line moves up to the next level instead of keeping the excess.
          local style = indent_mod.get_style(bufnr)
          if not style.tabs and style.width and style.width > 0 then
            local lead = (line:find("%S") or (#line + 1)) - 1
            prefix = prefix:sub((lead % style.width) + 1)
          end
          lines[row + 1] = prefix .. line
          line_shifts[row] = #prefix
        end
      end
    end
  end

  vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, lines)

  -- Shift selection ranges through the change like Helix's ChangeSet mapping:
  -- the `from` side of a range sticks after an inserted indent and the `to`
  -- side sticks before it, so a selection ending at the start of an indented
  -- line stays there instead of swallowing that line's new indentation. As in
  -- Helix every range keeps at least one grapheme, so a selection that
  -- collapses into a removed indent grows back to the first remaining
  -- character.
  local new_ranges = {}
  for _, r in ipairs(s.ranges) do
    local cmp = state_mod.pos_cmp(r.anchor, r.head)
    local function map_end(pos, after)
      local shift = line_shifts[pos.row] or 0
      if shift == 0 then
        return state_mod.pos_clone(pos)
      end
      if pos.col == 0 and not after then
        return state_mod.pos_clone(pos)
      end
      return state_mod.pos_new(pos.row, math.max(0, pos.col + shift))
    end
    local anchor = map_end(r.anchor, cmp <= 0)
    local head = map_end(r.head, cmp >= 0)
    table.insert(new_ranges, state_mod.range_min_width(bufnr, state_mod.range_new(anchor, head)))
  end
  s.ranges, s.primary_index = state_mod.normalize_selection(bufnr, new_ranges, s.primary_index)

  s.mode = "normal"
  s.submode = nil
end

-- Join lines inside selection (J, Alt-J), matching Helix's join_selections:
-- each newline plus the following line's indentation is replaced by a single
-- space, and the selections are mapped through that change instead of being
-- widened over the joined line.
function M.join_selections(bufnr, select_space)
  local s = state_mod.get_state(bufnr)
  local lines = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)
  local line_count = #lines

  local line_starts = {}
  local offset = 0
  for i, line in ipairs(lines) do
    line_starts[i] = offset
    offset = offset + #line + 1
  end

  local changes = {}
  local seen = {}
  local join_eof = false
  local len_lines = state_mod.len_lines(bufnr)
  for _, r in ipairs(s.ranges) do
    local start_row, end_row = state_mod.range_line_range(bufnr, r)
    if start_row == end_row then
      -- A single-line selection joins with the next line, clamped so that a
      -- selection on the last line joins Helix's empty final line.
      end_row = math.min(end_row + 1, len_lines - 1)
    end
    for row = start_row, end_row - 1 do
      if row + 1 >= line_count then
        -- Joining the last line with the empty line after the final newline
        -- only deletes that newline, leaving the document unterminated.
        if vim.bo[bufnr].endofline then
          join_eof = true
        end
      else
        local next_line = lines[row + 2] or ""
        local leading = #(next_line:match("^[ \t]*") or "")
        local from_off = line_starts[row + 1] + #lines[row + 1]
        local to_off = line_starts[row + 2] + leading
        -- A whitespace-only next line is joined without a separator.
        local text = (leading >= #next_line) and "" or " "
        local key = from_off .. ":" .. to_off .. ":" .. text
        if not seen[key] then
          seen[key] = true
          table.insert(changes, { from = from_off, to = to_off, text = text })
        end
      end
    end
  end
  if join_eof then
    -- `offset` is the Helix text length here; the final newline is its last
    -- character.
    table.insert(changes, { from = offset - 1, to = offset, text = "", eof = true })
  end

  if #changes == 0 then
    s.submode = nil
    return
  end

  table.sort(changes, function(a, b) return a.from < b.from end)

  -- Resolve the changes to positions and the selections to offsets before
  -- mutating the buffer: the mapping below works in pre-change coordinates.
  for _, ch in ipairs(changes) do
    if not ch.eof then
      ch.from_pos = state_mod.offset_to_pos(bufnr, ch.from)
      ch.to_pos = state_mod.offset_to_pos(bufnr, ch.to)
    end
  end
  local pre = {}
  for i, r in ipairs(s.ranges) do
    pre[i] = {
      range = r,
      a_off = state_mod.pos_to_offset(bufnr, r.anchor),
      h_off = state_mod.pos_to_offset(bufnr, r.head),
    }
  end

  for i = #changes, 1, -1 do
    local ch = changes[i]
    if not ch.eof then
      local replacement = (#ch.text > 0) and { ch.text } or {}
      vim.api.nvim_buf_set_text(bufnr, ch.from_pos.row, ch.from_pos.col, ch.to_pos.row, ch.to_pos.col, replacement)
    end
  end
  if join_eof then
    vim.bo[bufnr].endofline = false
  end

  -- Map a position through the changes, mirroring Helix's ChangeSet::map_pos.
  local function map_offset(off, after)
    local shift = 0
    for _, ch in ipairs(changes) do
      local ins_len = #ch.text
      local del_len = ch.to - ch.from
      if off < ch.from then
        break
      elseif off == ch.from then
        return ch.from + shift
      elseif off < ch.to then
        return ch.from + shift + (after and ins_len or 0)
      elseif off == ch.to then
        return ch.from + shift + ins_len
      else
        shift = shift + ins_len - del_len
      end
    end
    return off + shift
  end

  local new_ranges = {}
  for _, item in ipairs(pre) do
    local r = item.range
    local cmp = state_mod.pos_cmp(r.anchor, r.head)
    local anchor_after = (cmp <= 0)
    local head_after = (cmp >= 0)
    local a_off = map_offset(item.a_off, anchor_after)
    local h_off = map_offset(item.h_off, head_after)
    local mapped = state_mod.range_new(
      state_mod.offset_to_pos(bufnr, a_off),
      state_mod.offset_to_pos(bufnr, h_off),
      r.old_visual_col
    )
    table.insert(new_ranges, state_mod.range_min_width(bufnr, mapped))
  end

  if select_space then
    local selected = {}
    for _, ch in ipairs(changes) do
      if #ch.text > 0 then
        local pos = state_mod.offset_to_pos(bufnr, map_offset(ch.from, false))
        table.insert(selected, state_mod.range_new(pos, state_mod.pos_new(pos.row, pos.col + #ch.text)))
      end
    end
    if #selected > 0 then
      new_ranges = selected
    end
  end

  s.ranges, s.primary_index = state_mod.normalize_selection(bufnr, new_ranges, s.primary_index)
  -- Helix's join_selections leaves the mode untouched (it does not exit select
  -- mode), so a later motion still extends the selection.
  s.submode = nil
end

-- Increment / Decrement (Ctrl-a, Ctrl-x)
function M.increment(bufnr, delta)
  local s = state_mod.get_state(bufnr)
  for _, r in ipairs(s.ranges) do
    local text = state_mod.get_text_range(bufnr, state_mod.range_from(r), state_mod.range_to(r))
    local num = tonumber(text:match("([-%+]?%d+)"))
    if num then
      local new_num = tostring(num + delta)
      local replaced = text:gsub("([-%+]?%d+)", new_num, 1)
      local rep_lines = vim.split(replaced, "\n", { plain = true })
      state_mod.replace_range(bufnr, state_mod.range_from(r), state_mod.range_to(r), rep_lines)
    end
  end
  -- Helix's increment/decrement exit select mode.
  s.mode = "normal"
  s.submode = nil
end

-- Shell operations (|, !, Alt-!, $)
function M.shell_op(bufnr, kind, cmd)
  if not cmd or #cmd == 0 then return end
  local s = state_mod.get_state(bufnr)

  local reps = {}
  for i, r in ipairs(s.ranges) do
    local from_pos = state_mod.range_from(r)
    local to_pos = state_mod.range_to(r)
    local text = state_mod.get_text_range(bufnr, from_pos, to_pos)
    local from_off = state_mod.pos_to_offset(bufnr, from_pos)
    local to_off = state_mod.pos_to_offset(bufnr, to_pos)

    if kind == "pipe_to" then
      pcall(vim.fn.system, cmd, text)
    else
      local out = vim.fn.system(cmd, text)
      if text:sub(-1) ~= "\n" and out:sub(-1) == "\n" then
        out = out:sub(1, -2)
      end

      if kind == "pipe" then
        table.insert(reps, {
          idx = i,
          from_off = from_off,
          to_off = to_off,
          text = out,
        })
      elseif kind == "insert" then
        table.insert(reps, {
          idx = i,
          from_off = from_off,
          to_off = from_off,
          text = out,
        })
      elseif kind == "append" then
        table.insert(reps, {
          idx = i,
          from_off = to_off,
          to_off = to_off,
          text = out,
        })
      end
    end
  end

  if kind == "pipe_to" or #reps == 0 then return end

  table.sort(reps, function(a, b) return a.from_off < b.from_off end)
  local text = state_mod.get_text(bufnr)
  local pieces = {}
  local cursor = 0
  local out_len = 0
  for _, rep in ipairs(reps) do
    local kept = string.sub(text, cursor + 1, rep.from_off)
    table.insert(pieces, kept)
    out_len = out_len + #kept
    rep.new_from = out_len
    table.insert(pieces, rep.text)
    out_len = out_len + #rep.text
    rep.new_to = out_len
    cursor = rep.to_off
  end
  table.insert(pieces, string.sub(text, cursor + 1))
  state_mod.set_text(bufnr, table.concat(pieces))

  -- Update selections to span newly inserted/replaced output
  local new_ranges = {}
  for _, rep in ipairs(reps) do
    local start = state_mod.offset_to_pos(bufnr, rep.new_from)
    local finish = state_mod.offset_to_pos(bufnr, rep.new_to)
    new_ranges[rep.idx] = state_mod.range_min_width(bufnr, state_mod.range_new(start, finish))
  end
  for i = 1, #s.ranges do
    new_ranges[i] = new_ranges[i] or s.ranges[i]
  end

  s.ranges, s.primary_index = state_mod.normalize_selection(bufnr, new_ranges, s.primary_index)
  s.mode = "normal"
  s.submode = nil
end

-- Shell piping (|) - compatibility wrapper
function M.shell_pipe(bufnr, cmd)
  M.shell_op(bufnr, "pipe", cmd)
end

-- Repeat last insert (.)
function M.repeat_last_insert(bufnr, count)
  count = count or 1
  local s = state_mod.get_state(bufnr)
  if not s.last_insert or not s.last_insert.text or #s.last_insert.text == 0 then
    return
  end

  local inserted_text = string.rep(s.last_insert.text, count)
  local kind = s.last_insert.kind

  if kind == "c" then
    -- Change: replace current selections with inserted text
    local reps = {}
    for i, r in ipairs(s.ranges) do
      local from_off = state_mod.pos_to_offset(bufnr, state_mod.range_from(r))
      local to_off = state_mod.pos_to_offset(bufnr, state_mod.range_to(r))
      table.insert(reps, {
        idx = i,
        from_off = from_off,
        to_off = to_off,
        text = inserted_text,
      })
    end
    table.sort(reps, function(a, b) return a.from_off < b.from_off end)
    local text = state_mod.get_text(bufnr)
    local pieces = {}
    local cursor = 0
    local out_len = 0
    for _, rep in ipairs(reps) do
      local kept = string.sub(text, cursor + 1, rep.from_off)
      table.insert(pieces, kept)
      out_len = out_len + #kept
      rep.new_from = out_len
      table.insert(pieces, rep.text)
      out_len = out_len + #rep.text
      cursor = rep.to_off
    end
    table.insert(pieces, string.sub(text, cursor + 1))
    state_mod.set_text(bufnr, table.concat(pieces))

    local new_ranges = {}
    for _, rep in ipairs(reps) do
      local p = state_mod.offset_to_pos(bufnr, rep.new_from + #rep.text)
      new_ranges[rep.idx] = state_mod.range_point(bufnr, p)
    end
    s.ranges, s.primary_index = state_mod.normalize_selection(bufnr, new_ranges, s.primary_index)
  elseif kind == "a" or kind == "A" then
    -- Append after selection
    local reps = {}
    for i, r in ipairs(s.ranges) do
      local target_pos
      if kind == "A" then
        local cur = state_mod.range_cursor(bufnr, r)
        local lines = vim.api.nvim_buf_get_lines(bufnr, cur.row, cur.row + 1, false)
        target_pos = state_mod.pos_new(cur.row, #(lines[1] or ""))
      else
        target_pos = state_mod.range_to(r)
      end
      local off = state_mod.pos_to_offset(bufnr, target_pos)
      table.insert(reps, { idx = i, from_off = off, to_off = off, text = inserted_text })
    end
    table.sort(reps, function(a, b) return a.from_off < b.from_off end)
    local text = state_mod.get_text(bufnr)
    local pieces = {}
    local cursor = 0
    local out_len = 0
    for _, rep in ipairs(reps) do
      local kept = string.sub(text, cursor + 1, rep.from_off)
      table.insert(pieces, kept)
      out_len = out_len + #kept
      rep.new_from = out_len
      table.insert(pieces, rep.text)
      out_len = out_len + #rep.text
      cursor = rep.to_off
    end
    table.insert(pieces, string.sub(text, cursor + 1))
    state_mod.set_text(bufnr, table.concat(pieces))

    local new_ranges = {}
    for _, rep in ipairs(reps) do
      local p = state_mod.offset_to_pos(bufnr, rep.new_from + #rep.text)
      new_ranges[rep.idx] = state_mod.range_point(bufnr, p)
    end
    s.ranges, s.primary_index = state_mod.normalize_selection(bufnr, new_ranges, s.primary_index)
  elseif kind == "o" or kind == "O" then
    -- Open below or above
    local entries = {}
    for i, r in ipairs(s.ranges) do
      local ref
      if kind == "O" then
        ref = state_mod.range_from(r)
      else
        ref = state_mod.prev_grapheme_pos(bufnr, state_mod.range_to(r))
      end
      local line_count = vim.api.nvim_buf_line_count(bufnr)
      table.insert(entries, { idx = i, row = math.min(ref.row, line_count) })
    end
    table.sort(entries, function(a, b)
      if a.row ~= b.row then return a.row < b.row end
      return a.idx < b.idx
    end)

    local target_positions = {}
    local offset = 0
    for _, entry in ipairs(entries) do
      local ref_row = entry.row + offset
      local indent = indent_mod.indent_for_newline(bufnr, ref_row)
      local target_row = (kind == "o") and (ref_row + 1) or ref_row
      local new_line = indent .. inserted_text
      vim.api.nvim_buf_set_lines(bufnr, target_row, target_row, false, { new_line })
      target_positions[entry.idx] = state_mod.pos_new(target_row, #new_line)
      offset = offset + 1
    end

    local new_ranges = {}
    for i = 1, #s.ranges do
      local p = target_positions[i] or state_mod.pos_new(0, 0)
      table.insert(new_ranges, state_mod.range_point(bufnr, p))
    end
    s.ranges, s.primary_index = state_mod.normalize_selection(bufnr, new_ranges, s.primary_index)
  else
    -- Insert before selection (i, I, or default)
    local reps = {}
    for i, r in ipairs(s.ranges) do
      local target_pos
      if kind == "I" then
        local cur = state_mod.range_cursor(bufnr, r)
        local lines = vim.api.nvim_buf_get_lines(bufnr, cur.row, cur.row + 1, false)
        local line = lines[1] or ""
        local first_non_ws = line:find("%S")
        target_pos = state_mod.pos_new(cur.row, first_non_ws and (first_non_ws - 1) or 0)
      else
        target_pos = state_mod.range_from(r)
      end
      local off = state_mod.pos_to_offset(bufnr, target_pos)
      table.insert(reps, { idx = i, from_off = off, to_off = off, text = inserted_text })
    end
    table.sort(reps, function(a, b) return a.from_off < b.from_off end)
    local text = state_mod.get_text(bufnr)
    local pieces = {}
    local cursor = 0
    local out_len = 0
    for _, rep in ipairs(reps) do
      local kept = string.sub(text, cursor + 1, rep.from_off)
      table.insert(pieces, kept)
      out_len = out_len + #kept
      rep.new_from = out_len
      table.insert(pieces, rep.text)
      out_len = out_len + #rep.text
      cursor = rep.to_off
    end
    table.insert(pieces, string.sub(text, cursor + 1))
    state_mod.set_text(bufnr, table.concat(pieces))

    local new_ranges = {}
    for _, rep in ipairs(reps) do
      local p = state_mod.offset_to_pos(bufnr, rep.new_from + #rep.text)
      new_ranges[rep.idx] = state_mod.range_point(bufnr, p)
    end
    s.ranges, s.primary_index = state_mod.normalize_selection(bufnr, new_ranges, s.primary_index)
  end

  s.mode = "normal"
  s.submode = nil
end

return M
