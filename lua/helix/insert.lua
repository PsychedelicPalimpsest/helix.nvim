local state_mod = require("helix.state")
local render_mod = require("helix.render")
local indent_mod = require("helix.indent")

local M = {}

-- Buffers with an on_bytes attachment installed for multi-cursor insert sync.
-- Kept separate from "currently syncing" so re-entering insert does not attach
-- duplicate callbacks (which would apply every edit multiple times).
local attached_sync_buffers = {}

-- Prepare cursors for insert mode variants
function M.enter_insert(bufnr, kind)
  local s = state_mod.get_state(bufnr)
  local line_count = vim.api.nvim_buf_line_count(bufnr)
  local new_ranges = {}

  s.last_insert_kind = kind
  s.programmatic_inserted = nil

  -- Helix keeps the selection through `i` / `a` and maps it over the typed
  -- text when insert mode ends: `i` shifts the whole selection past the
  -- insertion, `a` keeps the anchor and lets the head follow the typed text.
  -- Record what is needed to reconstruct that on exit.
  local meta = nil
  if kind == "i" then
    meta = { kind = kind, items = {} }
    for i, r in ipairs(s.ranges) do
      local from_pos = state_mod.range_from(r)
      local to_pos = state_mod.range_to(r)
      meta.items[i] = {
        from0 = state_mod.pos_clone(from_pos),
        to0 = state_mod.pos_clone(to_pos),
        width = #state_mod.get_text_range(bufnr, from_pos, to_pos),
        forward = state_mod.pos_cmp(r.anchor, r.head) <= 0,
      }
    end
  end

  -- Inserting at Helix's empty final line needs a real line to type on. If
  -- that line is still empty when insert mode ends it has to go again, or the
  -- document would gain a line (see exit_insert).
  s.insert_virtual_row = nil
  local function resolve(pos)
    if state_mod.pos_is_eof(bufnr, pos) then
      s.insert_virtual_row = vim.api.nvim_buf_line_count(bufnr)
    end
    return state_mod.ensure_pos_line(bufnr, pos)
  end

  if kind == "i" then
    -- Insert before selection: cursor at from_pos
    for _, r in ipairs(s.ranges) do
      local p = resolve(state_mod.range_from(r))
      table.insert(new_ranges, state_mod.range_new(p, p))
    end
  elseif kind == "a" then
    -- Helix's append_mode first appends a line ending when a selection reaches
    -- the very end of the document, then widens every range by one grapheme
    -- (`Range::new(from, next_grapheme(to))`) and normalizes the result, so
    -- selections that were merely adjacent overlap and collapse into a single
    -- cursor.
    local text_len = #state_mod.get_text(bufnr)
    local needs_line_ending = false
    for _, r in ipairs(s.ranges) do
      local to_pos = state_mod.range_to(r)
      if state_mod.pos_cmp(state_mod.range_from(r), to_pos) < 0
        and state_mod.pos_to_offset(bufnr, to_pos) == text_len then
        needs_line_ending = true
        break
      end
    end
    if needs_line_ending then
      if vim.bo[bufnr].endofline then
        vim.api.nvim_buf_set_lines(bufnr, -1, -1, false, { "" })
      else
        vim.bo[bufnr].endofline = true
      end
    end

    local widened = {}
    for _, r in ipairs(s.ranges) do
      table.insert(widened, state_mod.range_new(
        state_mod.range_from(r),
        state_mod.next_grapheme_pos(bufnr, state_mod.range_to(r))
      ))
    end
    local merged, merged_primary = state_mod.normalize_selection(bufnr, widened, s.primary_index)
    s.primary_index = merged_primary

    meta = { kind = "a", items = {} }
    for i, r in ipairs(merged) do
      local from_pos = state_mod.range_from(r)
      local to_pos = state_mod.range_to(r)
      meta.items[i] = {
        from0 = state_mod.pos_clone(from_pos),
        to0 = state_mod.pos_clone(to_pos),
        width = #state_mod.get_text_range(bufnr, from_pos, to_pos),
        forward = true,
      }
      -- The block cursor of the widened range is the grapheme before its head,
      -- which is the old end of the range.
      local p = resolve(state_mod.range_cursor(bufnr, r))
      table.insert(new_ranges, state_mod.range_new(p, p))
    end
  elseif kind == "I" or kind == "A" then
    -- Insert at the line's first non-whitespace char / line end. Helix moves
    -- the cursor there with `put_cursor(pos, was_select_mode)`, so entering
    -- these from select mode extends the selection and keeps it.
    local was_select = (s.mode == "select")
    for _, r in ipairs(s.ranges) do
      local cur = resolve(state_mod.range_cursor(bufnr, r))
      local lines = vim.api.nvim_buf_get_lines(bufnr, cur.row, cur.row + 1, false)
      local line = lines[1] or ""
      local col
      if kind == "I" then
        local first_non_ws = line:find("%S")
        col = first_non_ws and (first_non_ws - 1) or 0
      else
        col = #line
      end
      local pos = state_mod.pos_new(cur.row, col)
      if was_select then
        table.insert(new_ranges, state_mod.range_put_cursor(bufnr, r, pos, true))
      else
        table.insert(new_ranges, state_mod.range_new(pos, pos))
      end
    end

    -- Helix assigns this selection through Selection::new, which merges
    -- overlapping ranges: entering from select mode can extend several
    -- selections onto the same line start, and they must collapse into one
    -- cursor before typing (Helix normalizes on every set_selection).
    new_ranges, s.primary_index = state_mod.normalize_selection(bufnr, new_ranges, s.primary_index)

    if was_select then
      meta = { kind = "bound", items = {} }
      for i, extended in ipairs(new_ranges) do
        meta.items[i] = {
          a_off = state_mod.pos_to_offset(bufnr, extended.anchor),
          h_off = state_mod.pos_to_offset(bufnr, extended.head),
          ins_off = state_mod.pos_to_offset(bufnr, state_mod.range_cursor(bufnr, extended)),
          forward = state_mod.pos_cmp(extended.anchor, extended.head) <= 0,
        }
      end
    end
  elseif kind == "o" or kind == "O" then
    -- Open below or above
    -- Collect unique rows in ascending order
    -- Helix's open() runs a change per selection, so two cursors on the same
    -- line get a line each instead of sharing one.
    local entries = {}
    for i, r in ipairs(s.ranges) do
      -- Helix opens above the line of the range's start and below the line of
      -- its last character, so a selection uses its far end, not its cursor.
      local ref
      if kind == "O" then
        ref = state_mod.range_from(r)
      else
        ref = state_mod.prev_grapheme_pos(bufnr, state_mod.range_to(r))
      end
      -- Keep Helix's logical row: the empty final line sits past the buffer's
      -- lines, and opening next to it appends at the end instead of clamping
      -- onto the last real line.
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
      -- Helix derives the new line's indentation from the line it is opened
      -- next to; earlier insertions have shifted that line down by `offset`.
      local ref_row = entry.row + offset
      local indent = indent_mod.indent_for_newline(bufnr, ref_row)
      local target_row = (kind == "o") and (ref_row + 1) or ref_row
      vim.api.nvim_buf_set_lines(bufnr, target_row, target_row, false, { indent })
      target_positions[entry.idx] = state_mod.pos_new(target_row, #indent)
      offset = offset + 1
    end

    for i = 1, #s.ranges do
      local p = target_positions[i] or state_mod.pos_new(0, 0)
      table.insert(new_ranges, state_mod.range_new(p, p))
    end
  end

  s.ranges = new_ranges
  s.insert_meta = meta
  local prim_start = s.ranges[s.primary_index] or s.ranges[1]
  s.insert_start_pos = prim_start and state_mod.pos_clone(state_mod.range_cursor(bufnr, prim_start)) or nil
  M.begin_insert(bufnr)
end

-- Shared tail for entering insert mode: position the cursor(s), wire up
-- multi-cursor syncing and hand over to Neovim's insert mode.
function M.begin_insert(bufnr)
  local s = state_mod.get_state(bufnr)
  s.mode = "insert"
  s.submode = nil

  -- Position hardware cursor
  local primary = s.ranges[s.primary_index] or s.ranges[1]
  if primary then
    local cur = state_mod.pos_for_buf(bufnr, state_mod.range_cursor(bufnr, primary))
    local win = vim.api.nvim_get_current_win()
    pcall(vim.api.nvim_win_set_cursor, win, { cur.row + 1, cur.col })
  end

  -- Setup multi-cursor syncing if > 1 cursor
  if #s.ranges > 1 then
    M.start_sync(bufnr)
  end

  -- Actually enter Neovim's insert mode so typed characters are inserted
  -- rather than being interpreted as Helix normal-mode bindings.
  vim.cmd("startinsert")
end

-- Helix's change of an all-whole-line selection deletes it and then calls
-- open(Open::Above): a new indented line is opened above every cursor.
function M.open_above_selections(bufnr)
  local s = state_mod.get_state(bufnr)
  s.insert_virtual_row = nil

  local entries = {}
  for i, r in ipairs(s.ranges) do
    local cur = state_mod.range_cursor(bufnr, r)
    table.insert(entries, { idx = i, row = cur.row })
  end
  table.sort(entries, function(a, b) return a.row < b.row end)

  local new_positions = {}
  local offset = 0
  for _, entry in ipairs(entries) do
    -- All indents come from the pre-insertion text, so read the line that the
    -- cursor is on (previous insertions above have shifted it by `offset`).
    local row = entry.row + offset
    local indent = indent_mod.indent_for_newline(bufnr, row)
    vim.api.nvim_buf_set_lines(bufnr, row, row, false, { indent })
    new_positions[entry.idx] = state_mod.pos_new(row, #indent)
    offset = offset + 1
  end

  local new_ranges = {}
  for i = 1, #s.ranges do
    local p = new_positions[i] or state_mod.pos_new(0, 0)
    table.insert(new_ranges, state_mod.range_new(p, p))
  end
  s.ranges = new_ranges
  s.insert_meta = nil
  M.begin_insert(bufnr)
end

-- Synchronize keystrokes / edits across all cursors in insert mode
function M.start_sync(bufnr)
  if attached_sync_buffers[bufnr] then return end
  local s = state_mod.get_state(bufnr)

  local is_applying = false
  local callback_id = nil

  local attach_ok = vim.api.nvim_buf_attach(bufnr, false, {
    on_bytes = function(...)
      -- Neovim may prepend the event name, so index from the buffer number.
      local args = { ... }
      local first = (type(args[1]) == "string") and 2 or 1
      local start_row, start_col = args[first + 2], args[first + 3]
      local old_end_row, old_end_col = args[first + 5], args[first + 6]
      local new_end_row, new_end_col = args[first + 8], args[first + 9]
      if is_applying or s.mode ~= "insert" or s.programmatic_inserting then return end
      if #s.ranges <= 1 then return end

      local primary = s.ranges[s.primary_index]
      if not primary then return end

      -- The edit was made at the primary cursor, so the other cursors still
      -- hold pre-change positions; map them through it the way Helix maps a
      -- selection (Assoc::AfterSticky), or every cursor after the primary would
      -- be off by the length of the edit.
      local old_end_abs_row = start_row + old_end_row
      local old_end_abs_col = (old_end_row == 0) and (start_col + old_end_col) or old_end_col
      local new_end_abs_row = start_row + new_end_row
      local new_end_abs_col = (new_end_row == 0) and (start_col + new_end_col) or new_end_col
      local function map_pos(pos)
        local r, c = pos.row, pos.col
        if r < start_row or (r == start_row and c < start_col) then
          return pos
        end
        if r > old_end_abs_row or (r == old_end_abs_row and c >= old_end_abs_col) then
          local row_shift = new_end_abs_row - old_end_abs_row
          local col_shift = (r == old_end_abs_row) and (new_end_abs_col - old_end_abs_col) or 0
          return state_mod.pos_new(r + row_shift, c + col_shift)
        end
        -- Inside the replaced text: land at the end of the replacement.
        local extra = 0
        if old_end_abs_row == start_row then
          extra = math.max(0, c - start_col)
        end
        return state_mod.pos_new(new_end_abs_row, new_end_abs_col + extra)
      end

      local end_col = (new_end_row == 0) and (start_col + new_end_col) or new_end_col
      local ok, text = pcall(vim.api.nvim_buf_get_text, bufnr, start_row, start_col, start_row + new_end_row, end_col, {})
      if not ok or not text then return end

      is_applying = true
      vim.schedule(function()
        if not vim.api.nvim_buf_is_valid(bufnr) or s.mode ~= "insert" then
          is_applying = false
          return
        end

        -- Apply to all other cursors in descending order
        local other_indices = {}
        for i = 1, #s.ranges do
          if i ~= s.primary_index then
            table.insert(other_indices, i)
          end
        end
        table.sort(other_indices, function(a, b)
          return state_mod.pos_cmp(state_mod.range_from(s.ranges[a]), state_mod.range_from(s.ranges[b])) > 0
        end)

        -- Cursors are updated from the end of the buffer backwards, so every
        -- edit is applied before a lower one. Each such edit shifts the
        -- cursors that were already updated (they all sit after it), which has
        -- to be mirrored here or they would end up on the wrong character.
        local updated = {}
        for _, idx in ipairs(other_indices) do
          local r = s.ranges[idx]
          local cur = map_pos(state_mod.range_cursor(bufnr, r))

          local delete_end_row = cur.row + old_end_row
          local delete_end_col = (old_end_row == 0) and (cur.col + old_end_col) or old_end_col

          pcall(vim.api.nvim_buf_set_text, bufnr, cur.row, cur.col, delete_end_row, delete_end_col, text)

          local new_col = (new_end_row == 0) and (cur.col + #table.concat(text, "")) or #text[#text]
          local new_p = state_mod.pos_new(cur.row + new_end_row, new_col)
          s.ranges[idx] = state_mod.range_new(new_p, new_p)

          for _, done in ipairs(updated) do
            local p = state_mod.range_from(s.ranges[done])
            local shifted
            if p.row == cur.row then
              shifted = state_mod.pos_new(cur.row + new_end_row,
                new_end_col + (p.col - (cur.col + old_end_col)))
            else
              shifted = state_mod.pos_new(p.row + new_end_row - old_end_row, p.col)
            end
            s.ranges[done] = state_mod.range_new(shifted, shifted)
          end
          table.insert(updated, idx)
        end

        -- Update primary cursor range position
        local win_cur = vim.api.nvim_win_get_cursor(vim.api.nvim_get_current_win())
        local new_prim_pos = state_mod.pos_new(win_cur[1] - 1, win_cur[2])
        s.ranges[s.primary_index] = state_mod.range_new(new_prim_pos, new_prim_pos)

        render_mod.render(bufnr)
        is_applying = false
      end)
    end,
    on_detach = function()
      attached_sync_buffers[bufnr] = nil
    end,
  })

  if attach_ok then
    attached_sync_buffers[bufnr] = true
  end
end

-- Exit insert mode and return to normal mode
function M.exit_insert(bufnr)
  local s = state_mod.get_state(bufnr)
  s.mode = "normal"
  s.submode = nil

  -- Leave Neovim's insert mode as well; the <Esc> mapping intercepts the
  -- default behavior, so this has to be explicit.
  vim.cmd("stopinsert")

  -- If this session materialized Helix's empty final line and left it empty,
  -- drop it again: the document ends with its final newline, not with a blank
  -- line. The line's position stays addressable as the virtual final line.
  if s.insert_virtual_row then
    local n = vim.api.nvim_buf_line_count(bufnr)
    local last = vim.api.nvim_buf_get_lines(bufnr, n - 1, n, false)[1]
    if last == "" and not vim.bo[bufnr].endofline then
      vim.api.nvim_buf_set_lines(bufnr, n - 1, n, false, {})
      vim.bo[bufnr].endofline = true
    end
    s.insert_virtual_row = nil
  end

  -- Update primary cursor from actual window position
  local win = vim.api.nvim_get_current_win()
  local primary_pos = nil
  if vim.api.nvim_win_is_valid(win) then
    local cur = vim.api.nvim_win_get_cursor(win)
    primary_pos = state_mod.pos_new(cur[1] - 1, cur[2])
    if s.ranges[s.primary_index] and not s.insert_meta then
      s.ranges[s.primary_index] = state_mod.range_point(bufnr, primary_pos)
    end
  end

  local meta = s.insert_meta
  s.insert_meta = nil

  local new_ranges = {}
  if meta then
    for i, r in ipairs(s.ranges) do
      local item = meta.items[i]
      -- Where this selection's insertion ended: the primary follows the
      -- window cursor, the other cursors their tracked point positions.
      local p = (i == s.primary_index and primary_pos) or state_mod.range_from(r)
      local target = p
      if item and meta.kind == "bound" then
        -- Map the selection Helix extended for `I`/`A` through the typed text:
        -- ends before the insertion stay, ends after it shift, and an end at
        -- the insertion point moves past it for the range's sticky side.
        local inset = item.ins_off
        local width = math.max(0, state_mod.pos_to_offset(bufnr, p) - inset)
        local function map_end(off, is_anchor)
          if off < inset then return off end
          if off > inset then return off + width end
          local after = (item.forward and is_anchor) or (not item.forward and not is_anchor)
          return after and (inset + width) or inset
        end
        target = state_mod.range_new(
          state_mod.offset_to_pos(bufnr, map_end(item.a_off, true)),
          state_mod.offset_to_pos(bufnr, map_end(item.h_off, false))
        )
      elseif item then
        if meta.kind == "i" then
          -- Helix's insert mode keeps the selection reversed, so both ends
          -- move with the typed text and the cursor stays at its left edge.
          local to_off = state_mod.pos_to_offset(bufnr, p) + item.width
          target = state_mod.range_new(state_mod.offset_to_pos(bufnr, to_off), p)
        else
          -- Append keeps the selection start and grows the head forward.
          target = state_mod.range_new(item.from0, p)
        end
      else
        target = state_mod.range_point(bufnr, p)
      end
      table.insert(new_ranges, target)
    end
  else
    -- Turn point ranges into 1-width selections
    for _, r in ipairs(s.ranges) do
      local p = state_mod.range_from(r)
      table.insert(new_ranges, state_mod.range_point(bufnr, p))
    end
  end

  if s.last_insert_kind then
    local txt = s.programmatic_inserted
    if not txt and primary_pos and s.insert_start_pos then
      if primary_pos.row == s.insert_start_pos.row and primary_pos.col >= s.insert_start_pos.col then
        local lines = vim.api.nvim_buf_get_lines(bufnr, primary_pos.row, primary_pos.row + 1, false)
        local line = lines[1] or ""
        txt = line:sub(s.insert_start_pos.col + 1, primary_pos.col)
      else
        local from = state_mod.pos_min(s.insert_start_pos, primary_pos)
        local to = state_mod.pos_max(s.insert_start_pos, primary_pos)
        txt = state_mod.get_text_range(bufnr, from, to)
      end
    end
    if txt and #txt > 0 then
      s.last_insert = { kind = s.last_insert_kind, text = txt }
    end
    s.last_insert_kind = nil
    s.insert_start_pos = nil
    s.programmatic_inserted = nil
  end

  s.ranges, s.primary_index = state_mod.normalize_selection(bufnr, new_ranges, s.primary_index)
  render_mod.render(bufnr, win)
end

-- Programmatic insert for tests and macro replay
function M.insert_char(bufnr, char)
  local s = state_mod.get_state(bufnr)
  s.programmatic_inserted = (s.programmatic_inserted or "") .. char
  s.programmatic_inserting = true
  -- Sort descending
  local sorted = {}
  for i, r in ipairs(s.ranges) do
    table.insert(sorted, { range = r, orig_idx = i })
  end
  table.sort(sorted, function(a, b)
    return state_mod.pos_cmp(state_mod.range_from(a.range), state_mod.range_from(b.range)) > 0
  end)

  local new_positions = {}
  for _, item in ipairs(sorted) do
    local cur = state_mod.range_cursor(bufnr, item.range)
    vim.api.nvim_buf_set_text(bufnr, cur.row, cur.col, cur.row, cur.col, { char })
    new_positions[item.orig_idx] = state_mod.pos_new(cur.row, cur.col + #char)
  end

  for i = 1, #s.ranges do
    local p = new_positions[i] or state_mod.pos_new(0, 0)
    s.ranges[i] = state_mod.range_new(p, p)
  end
  s.programmatic_inserting = false
end

function M.delete_char_backward(bufnr)
  local s = state_mod.get_state(bufnr)
  if s.programmatic_inserted and #s.programmatic_inserted > 0 then
    s.programmatic_inserted = s.programmatic_inserted:sub(1, -2)
  end
  s.programmatic_inserting = true
  local sorted = {}
  for i, r in ipairs(s.ranges) do
    table.insert(sorted, { range = r, orig_idx = i })
  end
  table.sort(sorted, function(a, b)
    return state_mod.pos_cmp(state_mod.range_from(a.range), state_mod.range_from(b.range)) > 0
  end)

  local new_positions = {}
  for _, item in ipairs(sorted) do
    local cur = state_mod.range_cursor(bufnr, item.range)
    if cur.col > 0 then
      local line = vim.api.nvim_buf_get_lines(bufnr, cur.row, cur.row + 1, false)[1] or ""
      local _, _, prev_c = require("helix.char").prev_char_at(line, cur.col)
      prev_c = prev_c or (cur.col - 1)
      vim.api.nvim_buf_set_text(bufnr, cur.row, prev_c, cur.row, cur.col, {})
      new_positions[item.orig_idx] = state_mod.pos_new(cur.row, prev_c)
    else
      new_positions[item.orig_idx] = cur
    end
  end

  for i = 1, #s.ranges do
    local p = new_positions[i] or state_mod.pos_new(0, 0)
    s.ranges[i] = state_mod.range_new(p, p)
  end
  s.programmatic_inserting = false
end

return M
