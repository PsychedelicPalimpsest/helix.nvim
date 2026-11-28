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

  local ok, regex = pcall(vim.regex, pattern)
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
  local target_match = nil
  if dir == "forward" then
    for _, m in ipairs(matches) do
      if m[1] >= cur_offset then
        target_match = m
        break
      end
    end
    -- Wrap around
    target_match = target_match or matches[1]
  else
    for i = #matches, 1, -1 do
      local m = matches[i]
      if m[2] <= cur_offset then
        target_match = m
        break
      end
    end
    -- Wrap around
    target_match = target_match or matches[#matches]
  end

  if target_match then
    local anchor = state_mod.offset_to_pos(bufnr, target_match[1])
    local head = state_mod.offset_to_pos(bufnr, target_match[2])
    local match_range = state_mod.range_new(anchor, head)

    if extend then
      -- In Select mode, add match to selection
      table.insert(s.ranges, match_range)
      s.ranges, s.primary_index = state_mod.normalize_selection(bufnr, s.ranges, #s.ranges)
    else
      -- In Normal mode, move primary selection to match
      s.ranges[s.primary_index] = match_range
      s.ranges, s.primary_index = state_mod.normalize_selection(bufnr, s.ranges, s.primary_index)
    end
  end
end

-- Search selection (*, Alt-*)
function M.search_selection(bufnr, word_boundaries)
  local s = state_mod.get_state(bufnr)
  local primary = s.ranges[s.primary_index] or s.ranges[1]
  local from_pos = state_mod.range_from(primary)
  local to_pos = state_mod.range_to(primary)
  local text = state_mod.get_text_range(bufnr, from_pos, to_pos)
  if #text == 0 then return end

  local escaped = vim.fn.escape(text, "\\/.*$^~[]")
  if word_boundaries then
    escaped = "\\<" .. escaped .. "\\>"
  end
  s.registers["/"] = { escaped }
  vim.fn.setreg("/", escaped)
end

return M
