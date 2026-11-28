local state_mod = require("helix.state")
local movement_mod = require("helix.movement")

local M = {}

-- Escape pattern for regex
local function escape_pattern(text)
  return text:gsub("([%(%)%.%%%+%-%*%?%[%]%^%$])", "%%%1")
end

-- Set search register (/ or other)
function M.set_search_pattern(bufnr, pattern, word_boundaries)
  local s = state_mod.get_state(bufnr)
  if word_boundaries then
    pattern = "\\<" .. pattern .. "\\>"
  end
  s.registers["/"] = { pattern }
  vim.fn.setreg("/", pattern)
end

-- Search forward / backward
function M.search_prompt(bufnr, dir)
  local prompt_str = (dir == "forward") and "/" or "?"
  local pattern = vim.fn.input({ prompt = prompt_str, cancelreturn = "__CANCELLED__" })
  if pattern == "__CANCELLED__" or #pattern == 0 then
    return
  end
  local s = state_mod.get_state(bufnr)
  s.registers["/"] = { pattern }
  vim.fn.setreg("/", pattern)
  M.search_next_or_prev(bufnr, dir, 1, s.mode == "select")
end

-- Search next or prev (n, N)
function M.search_next_or_prev(bufnr, dir, count, extend)
  count = count or 1
  local s = state_mod.get_state(bufnr)
  local pattern = (s.registers["/"] and s.registers["/"][1]) or vim.fn.getreg("/")
  if not pattern or #pattern == 0 then
    return
  end

  local buf_text = movement_mod.get_buffer_text(bufnr)
  local primary = s.ranges[s.primary_index] or s.ranges[1]
  local cur_offset = state_mod.pos_to_offset(bufnr, state_mod.range_to(primary))
  if dir == "backward" then
    cur_offset = state_mod.pos_to_offset(bufnr, state_mod.range_from(primary))
  end

  local regex_pat = pattern
  if not pattern:find("\\[cC]") then
    local has_upper = pattern:find("%u") ~= nil
    if not has_upper then
      regex_pat = "\\c" .. regex_pat
    end
  end

  local ok, regex = pcall(vim.regex, regex_pat)
  local matches = {}

  if ok and regex then
    local start = 0
    while start < #buf_text do
      local m_start, m_end = regex:match_str(buf_text:sub(start + 1))
      if not m_start then break end
      local abs_start = start + m_start
      local abs_end = start + m_end
      table.insert(matches, { abs_start, abs_end })
      if m_end == m_start then
        start = start + 1
      else
        start = abs_end
      end
    end
  else
    local start = 1
    while start <= #buf_text do
      local m_start, m_end = buf_text:find(pattern, start)
      if not m_start then break end
      table.insert(matches, { m_start - 1, m_end })
      start = math.max(start + 1, m_end + 1)
    end
  end

  if #matches == 0 then
    return
  end

  -- Find match relative to current cursor offset
  local primary = s.ranges[s.primary_index] or s.ranges[1]
  local cur_offset = state_mod.pos_to_offset(bufnr, (dir == "forward") and state_mod.range_to(primary) or state_mod.range_from(primary))
  local target_match = nil
  local initial_start_idx = nil

  if dir == "forward" then
    local start_idx = nil
    for idx, m in ipairs(matches) do
      if m[1] >= cur_offset then
        start_idx = idx
        break
      end
    end
    -- Wrap around
    start_idx = start_idx or 1
    initial_start_idx = start_idx
    local target_idx = ((start_idx - 1 + (count - 1)) % #matches) + 1
    target_match = matches[target_idx]
  else
    local start_idx = nil
    for idx = #matches, 1, -1 do
      local m = matches[idx]
      if m[2] <= cur_offset then
        start_idx = idx
        break
      end
    end
    -- Wrap around
    start_idx = start_idx or #matches
    initial_start_idx = start_idx
    local target_idx = (((start_idx - 1 - (count - 1)) % #matches + #matches) % #matches) + 1
    target_match = matches[target_idx]
  end

  if target_match then
    local anchor = state_mod.offset_to_pos(bufnr, target_match[1])
    local head = state_mod.offset_to_pos(bufnr, target_match[2])
    local range = state_mod.range_new(anchor, head)
    if state_mod.pos_cmp(primary.anchor, primary.head) > 0 then
      range = state_mod.range_new(head, anchor)
    end

    if not extend then
      s.ranges[s.primary_index] = range
      s.ranges, s.primary_index = state_mod.normalize_selection(bufnr, s.ranges, s.primary_index)
    else
      local start_idx = initial_start_idx
      for step = 0, count - 1 do
        local m_idx
        if dir == "forward" then
          m_idx = ((start_idx - 1 + step) % #matches) + 1
        else
          m_idx = (((start_idx - 1 - step) % #matches + #matches) % #matches) + 1
        end
        local m = matches[m_idx]
        local a = state_mod.offset_to_pos(bufnr, m[1])
        local h = state_mod.offset_to_pos(bufnr, m[2])
        local r = state_mod.range_new(a, h)
        if state_mod.pos_cmp(primary.anchor, primary.head) > 0 then
          r = state_mod.range_new(h, a)
        end
        table.insert(s.ranges, r)
      end
      s.ranges, s.primary_index = state_mod.normalize_selection(bufnr, s.ranges, #s.ranges)
    end
  end
end

local function char_is_word(ch)
  return ch ~= nil and ch:match("[%w_]") ~= nil
end

local function is_at_word_start(text, index)
  if index >= #text then
    return false
  end
  local ch = text:sub(index + 1, index + 1)
  if index == 0 then
    return char_is_word(ch)
  end
  local prev_ch = text:sub(index, index)
  return not char_is_word(prev_ch) and char_is_word(ch)
end

local function is_at_word_end(text, index)
  if index == 0 or index >= #text then
    return false
  end
  local ch = text:sub(index + 1, index + 1)
  local prev_ch = text:sub(index, index)
  return char_is_word(prev_ch) and not char_is_word(ch)
end

-- Search selection (*, Alt-*)
function M.search_selection(bufnr, word_boundaries)
  local s = state_mod.get_state(bufnr)
  local buf_text = movement_mod.get_buffer_text(bufnr)
  local seen = {}
  local patterns = {}

  for _, r in ipairs(s.ranges) do
    local from_pos = state_mod.range_from(r)
    local to_pos = state_mod.range_to(r)
    local from_off = state_mod.pos_to_offset(bufnr, from_pos)
    local to_off = state_mod.pos_to_offset(bufnr, to_pos)
    local text = state_mod.get_text_range(bufnr, from_pos, to_pos)

    if #text > 0 and not seen[text] then
      seen[text] = true
      local escaped = vim.fn.escape(text, "\\/.*$^~[]")

      if word_boundaries then
        local is_start = is_at_word_start(buf_text, from_off)
        local is_end = is_at_word_end(buf_text, to_off)

        if is_start then
          escaped = "\\<" .. escaped
        end
        if is_end then
          escaped = escaped .. "\\>"
        end
      end

      table.insert(patterns, escaped)
    end
  end

  if #patterns == 0 then return end

  local final_pattern
  if #patterns == 1 then
    final_pattern = patterns[1]
  else
    final_pattern = "\\%(" .. table.concat(patterns, "\\|") .. "\\)"
  end

  s.registers["/"] = { final_pattern }
  vim.fn.setreg("/", final_pattern)
end

return M
